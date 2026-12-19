import http from 'k6/http';
import { Rate } from 'k6/metrics';

const { MODE, BASE_URL, REPORT_ID, OUT, SETUP_ID, APP_SHA, SCRIPT_SHA } = __ENV;
const model = __ENV.EIGHTD_EXPECTED_MODEL_VERSION || null;
const negative = __ENV.NEGATIVE_TEST === 'true';
const continuity = MODE === 'continuity';
const loopback = /^http:\/\/(?:127\.0\.0\.1|localhost|\[::1\]):([1-9]\d{0,4})$/.exec(BASE_URL);
if (!(loopback && Number(loopback[1]) <= 65535) &&
    BASE_URL !== 'http://frontend.eightd-demo.svc.cluster.local:8080') {
    throw new Error('BASE_URL must be a loopback HTTP origin with port or the eightd-demo frontend Service');
}
if (!/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(REPORT_ID)) {
    throw new Error('REPORT_ID must be the UUID of a completed demo report');
}
if (model && !/^[a-f0-9]{16}$/.test(model)) throw new Error('Invalid EIGHTD_EXPECTED_MODEL_VERSION');
if (!['warmup', 'steady', 'continuity'].includes(MODE)) throw new Error('Unknown MODE');
if (MODE !== 'warmup') {
    if (negative) throw new Error('NEGATIVE_TEST is only for warmup');
    if (!OUT || !OUT.endsWith('.json')) throw new Error('Set OUT to a new .json path');
    if (!SETUP_ID || !/^[\w.-]{1,80}$/.test(SETUP_ID)) throw new Error('Set SETUP_ID for this machine and network');
    if (![APP_SHA, SCRIPT_SHA].every(sha => /^[a-f0-9]{40}$/.test(sha))) {
        throw new Error('Set APP_SHA and SCRIPT_SHA to full Git commit IDs');
    }
}

const seconds = continuity ? Number(__ENV.CONTINUITY_SECONDS || 600) : MODE === 'warmup' ? 30 : 120;
if (!Number.isInteger(seconds) || seconds < 3 || seconds > 3600) {
    throw new Error('CONTINUITY_SECONDS must be an integer from 3 to 3600');
}
const api = BASE_URL + '/api/cnma/EIGHTD_SRV';
const description = 'Retaining clip missing from completed assembly';
const invalid = new Rate('invalid_payload');
const only200 = http.expectedStatuses(200);

function scenario(exec, rate) {
    return {
        executor: 'constant-arrival-rate', exec, rate, timeUnit: '1s', duration: seconds + 's',
        preAllocatedVUs: 10, maxVUs: 30, gracefulStop: '6s',
    };
}

export const options = {
    scenarios: continuity
        ? { reports: scenario('reports', 1) }
        : { reports: scenario('reports', 8), suggest: scenario('suggest', 2) },
    systemTags: ['status', 'method', 'name', 'scenario', 'expected_response', 'error_code'],
    summaryTrendStats: ['count', 'p(95)'],
    // An intentional outage is a measurement. Only enforce sampling in this mode.
    // k6 constant-arrival-rate may emit one extra tick at t=duration (dropped==0).
    thresholds: continuity ? {
        http_reqs: ['count>=' + seconds, 'count<=' + (seconds + 1)],
        dropped_iterations: ['count==0'],
    } : {
        'http_req_duration{route:reports}': [negative ? 'p(95)<0' : 'p(95)<500'],
        'http_req_duration{route:suggest}': ['p(95)<1000'],
        'http_reqs{route:reports}': ['count>=' + 8 * seconds, 'count<=' + (8 * seconds + 1)],
        'http_reqs{route:suggest}': ['count>=' + 2 * seconds, 'count<=' + (2 * seconds + 1)],
        http_req_failed: ['rate<0.01'],
        invalid_payload: ['rate==0'],
        dropped_iterations: ['count==0'],
    },
};

function params(route) {
    return { tags: { name: route, route }, timeout: '5s', redirects: 0, responseCallback: only200 };
}

function validBody(response, matches) {
    try {
        return response.status === 200 && !response.error_code && matches(response.json());
    } catch {
        return false;
    }
}

export function reports() {
    const startedAt = continuity && new Date().toISOString();
    const res = http.get(api + '/Reports(' + REPORT_ID + ')?$select=ID,status', params('reports'));
    const valid = validBody(res, row => row.ID === REPORT_ID && row.status === 'Analyzed');
    invalid.add(res.status === 200 && !valid, { route: 'reports' });
    if (continuity) {
        // VUs can finish out of order. Keep request start times and no response bodies.
        console.log(JSON.stringify({
            startedAt, reportId: REPORT_ID, status: res.status, contentOk: valid,
            timeout: res.error_code === 1050 || /timeout|timed out|deadline exceeded/i.test(res.error || ''),
        }));
    }
}

export function suggest() {
    const res = http.post(api + '/suggestDefectGroup', JSON.stringify({ description }), {
        ...params('suggest'), headers: { 'Content-Type': 'application/json' },
    });
    const valid = validBody(res, row => row.defectGroup === 'assembly' &&
        typeof row.modelVersion === 'string' && /^[a-f0-9]{16}$/.test(row.modelVersion) &&
        (!model || row.modelVersion === model));
    invalid.add(res.status === 200 && !valid, { route: 'suggest' });
}

export function handleSummary(data) {
    const values = key => data.metrics[key]?.values || {};
    function route(name) {
        const duration = values('http_req_duration{route:' + name + '}');
        return {
            requests: values('http_reqs{route:' + name + '}').count ?? 0,
            samples: duration.count ?? 0, p95Ms: duration['p(95)'] ?? null,
        };
    }
    const summary = {
        mode: MODE, baseUrl: BASE_URL, reportId: REPORT_ID, expectedModelVersion: model,
        setupId: SETUP_ID, appSha: APP_SHA, scriptSha: SCRIPT_SHA,
        endedAt: new Date().toISOString(), seconds, elapsedMs: data.state.testRunDurationMs,
        requests: values('http_reqs').count ?? 0, dropped: values('dropped_iterations').count ?? 0,
        httpFailed: values('http_req_failed'), invalidPayload: values('invalid_payload'),
    };
    if (!continuity) {
        summary.reports = route('reports');
        summary.suggest = route('suggest');
    }
    const json = JSON.stringify(summary, null, 2) + '\n';
    return MODE === 'warmup' ? { stdout: json } : { stdout: json, [OUT]: json };
}
