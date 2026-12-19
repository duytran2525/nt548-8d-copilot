// Preloaded only in the smoke CLI subprocess. Never contact a running demo.
const report = {
    ID: process.env.EIGHTD_SMOKE_REPORT_ID,
    status: 'Analyzed',
    disciplines: Array.from({ length: 8 }, (_, index) => {
        const sequence = index + 1;
        const code = 'D' + sequence;
        return { code, sequence, summary: 'NT548 demo ' + code, content: 'NT548 demo content ' + code };
    }),
};

function classify(description) {
    if (/scratch|paint|coating/i.test(description)) return 'surface';
    if (/diameter|width|tolerance/i.test(description)) return 'dimensional';
    if (/clip|assembly|bolt/i.test(description)) return 'assembly';
    throw new Error('Unrecognized smoke classifier input');
}

globalThis.fetch = async (url, options = {}) => {
    const { pathname } = new URL(url);
    const base = '/api/cnma/EIGHTD_SRV';
    if (pathname === '/health/ready') return Response.json({ status: 'ready' });
    if (pathname === base + '/Reports(' + report.ID + ')') return Response.json(report);
    if (pathname === base + '/suggestDefectGroup' && options.method === 'POST') {
        const { description } = JSON.parse(options.body);
        const group = classify(description);
        const other = group === 'assembly' ? 'surface' : 'assembly';
        return Response.json({
            defectGroup: process.env.TEST_WRONG_GROUP === group ? other : group,
            confidence: 0.95,
            modelVersion: process.env.TEST_MISMATCH_GROUP === group
                ? '0123456789abcdef' : process.env.TEST_ACTUAL_MODEL_VERSION,
        });
    }
    throw new Error('Unexpected smoke request');
};
