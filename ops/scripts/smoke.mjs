const root = process.env.EIGHTD_SMOKE_URL ?? 'http://127.0.0.1:8088';
const expectedId = process.env.EIGHTD_SMOKE_REPORT_ID;
const modelRequired = process.env.EIGHTD_SMOKE_MODEL !== 'false';
const base = '/api/cnma/EIGHTD_SRV';

async function fetchJson(path, options) {
    const result = await fetch(new URL(path, root), {
        ...options, signal: AbortSignal.timeout(6000),
    });
    if (!result.ok) throw new Error(path + ' returned HTTP ' + result.status);
    return result.json();
}

async function main() {
    if (expectedId && !/^[a-f0-9-]{36}$/i.test(expectedId)) throw new Error('Invalid report ID');
    const start = Date.now();
    const ready = await fetchJson('/health/ready');
    if (ready.status !== 'ready') throw new Error('Unexpected readiness response');
    const path = expectedId
        ? '/Reports(' + expectedId + ')?$select=ID'
        : '/Reports?$select=ID&$orderby=ID&$top=1';
    const report = await fetchJson(base + path);
    const reportId = expectedId ? report.ID : report.value?.[0]?.ID;
    if (typeof reportId !== 'string' || (expectedId && reportId !== expectedId)) {
        throw new Error('The expected 8D report could not be read');
    }
    const result = { status: 'passed', reportId };
    if (modelRequired) {
        const prediction = await fetchJson(base + '/suggestDefectGroup', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ description: 'Retaining clip missing from completed assembly' }),
        });
        if (prediction.defectGroup !== 'assembly' || !/^[a-f0-9]{16}$/.test(prediction.modelVersion)) {
            throw new Error('The definition of the model smoke case was not satisfied');
        }
        result.modelVersion = prediction.modelVersion;
    }
    result.durationMs = Date.now() - start;
    console.log(JSON.stringify(result));
}

main().catch((error) => {
    console.error(JSON.stringify({ status: 'failed', reason: error.message }));
    process.exitCode = 1;
});
