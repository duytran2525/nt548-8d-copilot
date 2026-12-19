import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { test } from 'node:test';

// Load the actual k6 module with in-memory HTTP/metric substitutes. No network.
const env = {
    MODE: 'steady', BASE_URL: 'http://127.0.0.1:8088', OUT: 'run.json',
    REPORT_ID: '00000000-0000-0000-0000-000000000001', SETUP_ID: 'local',
    APP_SHA: 'a'.repeat(40), SCRIPT_SHA: 'b'.repeat(40),
};
const model = '0123456789abcdef';
const report = { ID: env.REPORT_ID, status: 'Analyzed' };
const suggestion = { defectGroup: 'assembly', modelVersion: model };
const requests = [];
const rates = [];
let response;
function request(...args) {
    requests.push(args);
    return response;
}
globalThis.http = { get: request, post: request, expectedStatuses: status => status };
globalThis.Rate = class {
    constructor(name) { assert.equal(name, 'invalid_payload'); }
    add(value, tags) { rates.push([value, tags.route]); }
};
registerHooks({
    resolve(specifier, context, next) {
        if (specifier === 'k6/http') return { shortCircuit: true, url: 'data:text/javascript,export default globalThis.http' };
        if (specifier === 'k6/metrics') return { shortCircuit: true, url: 'data:text/javascript,export const Rate = globalThis.Rate' };
        const result = next(specifier, context);
        return specifier.startsWith('./eightd.js?') ? { ...result, format: 'module' } : result;
    },
});
let run = 0;
function load(overrides = {}) {
    globalThis.__ENV = { ...env, ...overrides };
    requests.length = rates.length = 0;
    return import('./eightd.js?run=' + ++run);
}

test('only the demo Service or loopback, valid identifiers and explicit modes are allowed', async () => {
    for (const BASE_URL of ['http://localhost:8088', 'http://[::1]:8089',
        'http://frontend.eightd-demo.svc.cluster.local:8080']) await load({ BASE_URL });
    for (const BASE_URL of ['http://localhost:0', 'http://127.0.0.1:65536', 'http://example.org:8088',
        'http://localhost:80@example.org', 'http://frontend:8080', 'http://localhost:80/path']) {
        await assert.rejects(load({ BASE_URL }), /BASE_URL/);
    }
    for (const overrides of [{ MODE: '' }, { APP_SHA: 'abc' }, { SCRIPT_SHA: '' }, { SETUP_ID: '' },
        { OUT: '' }, { REPORT_ID: 'x' }, { EIGHTD_EXPECTED_MODEL_VERSION: 'invalid' },
        { MODE: 'continuity', CONTINUITY_SECONDS: '3.5' }, { NEGATIVE_TEST: 'true' }]) {
        await assert.rejects(load(overrides));
    }
});

test('steady sends one request per iteration and enforces route and sample thresholds', async () => {
    const { options, reports, suggest } = await load();
    for (const [route, rate] of [['reports', 8], ['suggest', 2]]) {
        assert.deepEqual(options.scenarios[route], {
            executor: 'constant-arrival-rate', exec: route, rate, timeUnit: '1s', duration: '120s',
            preAllocatedVUs: 10, maxVUs: 30, gracefulStop: '6s',
        });
        assert.deepEqual(options.thresholds['http_reqs{route:' + route + '}'], [
            'count>=' + rate * 120,
            'count<=' + (rate * 120 + 1),
        ]);
    }
    assert.deepEqual(options.thresholds['http_req_duration{route:reports}'], ['p(95)<500']);
    assert.deepEqual(options.thresholds['http_req_duration{route:suggest}'], ['p(95)<1000']);
    assert.deepEqual(options.thresholds.http_req_failed, ['rate<0.01']);
    assert.deepEqual(options.thresholds.invalid_payload, ['rate==0']);
    assert.deepEqual(options.thresholds.dropped_iterations, ['count==0']);
    assert.ok(!options.systemTags.includes('url'));
    response = { status: 200, json: () => report };
    reports();
    response = { status: 200, json: () => suggestion };
    suggest();
    const api = env.BASE_URL + '/api/cnma/EIGHTD_SRV';
    const params = route => ({ tags: { name: route, route }, timeout: '5s', redirects: 0, responseCallback: 200 });
    assert.deepEqual(requests, [
        [api + '/Reports(' + env.REPORT_ID + ')?$select=ID,status', params('reports')],
        [api + '/suggestDefectGroup', '{"description":"Retaining clip missing from completed assembly"}',
            { ...params('suggest'), headers: { 'Content-Type': 'application/json' } }],
    ]);
    assert.deepEqual(rates, [[false, 'reports'], [false, 'suggest']]);
});

test('bad 200 responses count separately from HTTP errors, including a wrong but well-formed version', async () => {
    const { reports, suggest } = await load({ EIGHTD_EXPECTED_MODEL_VERSION: model });
    for (const body of [{ ...report, ID: 'other' }, { ...report, status: 'Failed' }, null]) {
        response = { status: 200, json: () => body };
        reports();
        assert.deepEqual(rates.at(-1), [true, 'reports']);
    }
    response = { status: 200, json: () => JSON.parse('<html>') };
    suggest();
    assert.deepEqual(rates.at(-1), [true, 'suggest']);
    for (const update of [{ defectGroup: 'surface' }, { modelVersion: 'f'.repeat(16) }, { modelVersion: 'bad' }]) {
        response = { status: 200, json: () => ({ ...suggestion, ...update }) };
        suggest();
        assert.deepEqual(rates.at(-1), [true, 'suggest']);
    }
    response = { status: 503 };
    reports();
    assert.deepEqual(rates.at(-1), [false, 'reports']);
});

test('warmup is separate and only the negative warmup has an impossible threshold', async () => {
    const { options, handleSummary } = await load({ MODE: 'warmup', NEGATIVE_TEST: 'true', OUT: undefined });
    assert.equal(options.scenarios.reports.duration, '30s');
    assert.deepEqual(options.thresholds['http_req_duration{route:reports}'], ['p(95)<0']);
    assert.deepEqual(Object.keys(handleSummary({ state: {}, metrics: {} })), ['stdout']);
});

test('summary retains distinct route counters, durations, failures and provenance', async () => {
    const { handleSummary } = await load({ EIGHTD_EXPECTED_MODEL_VERSION: model });
    const rate = { rate: 0, passes: 0, fails: 1200 };
    const output = handleSummary({ state: { testRunDurationMs: 120015 }, metrics: {
        http_reqs: { values: { count: 1200 } }, dropped_iterations: { values: { count: 1 } },
        http_req_failed: { values: rate }, invalid_payload: { values: rate },
        'http_reqs{route:reports}': { values: { count: 960 } },
        'http_reqs{route:suggest}': { values: { count: 240 } },
        'http_req_duration{route:reports}': { values: { count: 959, 'p(95)': 20 } },
        'http_req_duration{route:suggest}': { values: { count: 240, 'p(95)': 60 } },
    } });
    assert.equal(output[env.OUT], output.stdout);
    const data = JSON.parse(output.stdout);
    assert.deepEqual(data.reports, { requests: 960, samples: 959, p95Ms: 20 });
    assert.deepEqual(data.suggest, { requests: 240, samples: 240, p95Ms: 60 });
    assert.equal(data.dropped, 1);
    assert.equal(data.expectedModelVersion, model);
    assert.equal(data.appSha, env.APP_SHA);
    assert.equal(data.scriptSha, env.SCRIPT_SHA);
    assert.equal(data.setupId, env.SETUP_ID);
    assert.equal(data.elapsedMs, 120015);
    assert.deepEqual(data.invalidPayload, rate);
});

test('continuity records UTC and timeout, HTTP and content failures without steady gates', async t => {
    const { options, reports } = await load({ MODE: 'continuity' });
    assert.deepEqual(Object.keys(options.scenarios), ['reports']);
    assert.equal(options.scenarios.reports.rate, 1);
    assert.deepEqual(options.thresholds, { http_reqs: ['count>=600', 'count<=601'], dropped_iterations: ['count==0'] });
    const lines = [];
    t.mock.method(console, 'log', line => lines.push(JSON.parse(line)));
    for (response of [{ status: 0, error_code: 1050 }, { status: 503 },
        { status: 200, json: () => null }, { status: 200, json: () => report }]) reports();
    assert.deepEqual(lines.map(row => [row.status, row.timeout, row.contentOk]),
        [[0, true, false], [503, false, false], [200, false, false], [200, false, true]]);
    for (const row of lines) {
        assert.equal(row.reportId, env.REPORT_ID);
        assert.equal(new Date(row.startedAt).toISOString(), row.startedAt);
    }
});
