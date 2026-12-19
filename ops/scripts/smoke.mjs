import { assertReportId, SmokeError, waitForReport } from './report-check.mjs';

const root = process.env.EIGHTD_SMOKE_URL ?? 'http://127.0.0.1:8088';
const expectedId = process.env.EIGHTD_SMOKE_REPORT_ID;
const strict = process.env.EIGHTD_SMOKE_STRICT === 'true';
const expectedHash = process.env.EIGHTD_EXPECTED_REPORT_SHA256;
const expectedVersion = process.env.EIGHTD_EXPECTED_MODEL_VERSION;
const base = '/api/cnma/EIGHTD_SRV';
const versionPattern = /^[a-f0-9]{16}$/;
const predictions = [
    ['assembly', 'Retaining clip missing from completed assembly'],
    ['surface', 'Shallow scratch across the painted door after polishing'],
    ['dimensional', 'Bore diameter measured above the upper tolerance limit'],
];

async function fetchJson(path, options = {}) {
    const result = await fetch(new URL(path, root), {
        signal: options.signal ?? AbortSignal.timeout(6000), ...options,
    });
    if (!result.ok) throw new SmokeError(path + ' returned HTTP ' + result.status);
    try {
        return await result.json();
    } catch {
        throw new SmokeError('Could not read JSON response');
    }
}

async function checkPrediction([group, description]) {
    const prediction = await fetchJson(base + '/suggestDefectGroup', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ description }),
    });
    if (prediction?.defectGroup !== group) throw new SmokeError('Expected defect group ' + group);
    const version = prediction.modelVersion;
    if (typeof version !== 'string' || !versionPattern.test(version)
        || (expectedVersion !== undefined && version !== expectedVersion)) {
        throw new SmokeError('Unexpected model version for ' + group);
    }
    return version;
}

async function main() {
    if (strict || expectedId || expectedHash !== undefined) assertReportId(expectedId);
    if (expectedHash !== undefined && !/^[a-f0-9]{64}$/.test(expectedHash)) {
        throw new SmokeError('Invalid expected report SHA256');
    }
    if ((strict || expectedVersion !== undefined) && !versionPattern.test(expectedVersion ?? '')) {
        throw new SmokeError('Invalid expected model version');
    }
    const start = Date.now();
    const ready = await fetchJson('/health/ready');
    if (ready?.status !== 'ready') throw new SmokeError('Unexpected readiness response');
    const result = { status: 'passed' };
    if (expectedId) {
        const path = base + '/Reports(' + expectedId + ')?$select=ID,status'
            + '&$expand=disciplines($select=code,sequence,summary,content)';
        const report = await waitForReport(signal => fetchJson(path, { signal }), expectedId);
        if (expectedHash !== undefined && report.reportSha256 !== expectedHash) {
            throw new SmokeError('Report SHA256 mismatch');
        }
        result.reportId = report.reportId;
        result.reportStatus = report.status;
        result.codes = report.codes;
        result.reportSha256 = report.reportSha256;
    } else {
        const report = await fetchJson(base + '/Reports?$select=ID&$orderby=ID&$top=1');
        result.reportId = report?.value?.[0]?.ID;
        assertReportId(result.reportId);
    }
    if (strict || expectedVersion !== undefined || process.env.EIGHTD_SMOKE_MODEL !== 'false') {
        const cases = strict ? predictions : predictions.slice(0, 1);
        const versions = await Promise.all(cases.map(checkPrediction));
        result.modelVersion = versions[0];
    }
    result.durationMs = Date.now() - start;
    console.log(JSON.stringify(result));
}

main().catch(error => {
    const reason = error instanceof SmokeError ? error.message : 'Smoke request failed or timed out';
    console.error(JSON.stringify({ status: 'failed', reason }));
    process.exitCode = 1;
});
