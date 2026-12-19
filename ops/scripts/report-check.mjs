import { createHash } from 'node:crypto';

const codes = ['D1', 'D2', 'D3', 'D4', 'D5', 'D6', 'D7', 'D8'];
const maxWaitMs = 120_000;

// Only expose errors with fixed diagnostics to the smoke CLI. A JSON parse error
// or a fetch exception can include response content or credentials from the URL.
export class SmokeError extends Error {}

export function assertReportId(id) {
    if (typeof id !== 'string' || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(id)) {
        throw new SmokeError('Invalid report ID');
    }
}

function assertMatchingReport(row, expectedId) {
    assertReportId(expectedId);
    if (row?.ID !== expectedId) throw new SmokeError('Report ID mismatch');
}

export function validateReport(row, expectedId) {
    assertMatchingReport(row, expectedId);
    if (row.status === 'Failed') throw new SmokeError('Report analysis Failed');
    if (row.status !== 'Analyzed') throw new SmokeError('Expected an Analyzed report');
    if (!Array.isArray(row.disciplines) || row.disciplines.length !== codes.length) {
        throw new SmokeError('Expected exactly eight disciplines');
    }
    const fixture = row.disciplines.some(step => /^NT548 demo\b/.test(step?.summary));
    const disciplines = row.disciplines.map(step => {
        const { code, sequence, summary, content } = step ?? {};
        if (!Number.isInteger(sequence) || typeof summary !== 'string' || !summary.trim()
            || typeof content !== 'string' || !content.trim()
            || summary === 'Not generated. The model omitted this discipline.') {
            throw new SmokeError('Invalid or incomplete discipline');
        }
        if (fixture && /^NT548 demo (D[1-8])\b/.exec(summary)?.[1] !== code) {
            throw new SmokeError('Unexpected demo discipline marker');
        }
        return { code, sequence, summary, content };
    }).sort((a, b) => a.sequence - b.sequence);
    if (!codes.every((code, i) => disciplines[i].code === code && disciplines[i].sequence === i + 1)) {
        throw new SmokeError('Expected unique D1–D8 in sequence');
    }
    const stable = JSON.stringify({ ID: row.ID, status: row.status, disciplines });
    const reportSha256 = createHash('sha256').update(stable).digest('hex');
    return { reportId: row.ID, status: row.status, codes: [...codes], reportSha256 };
}

async function readReport(fetchReport, budgetMs) {
    const controller = new AbortController();
    let timer;
    const timeout = new Promise((_, reject) => {
        timer = setTimeout(() => {
            reject(new SmokeError('Report request timed out'));
            controller.abort();
        }, Math.min(6000, budgetMs));
    });
    try {
        return await Promise.race([fetchReport(controller.signal), timeout]);
    } finally {
        clearTimeout(timer);
    }
}

export async function waitForReport(fetchReport, expectedId, timeoutMs = maxWaitMs) {
    const deadline = Date.now() + Math.min(timeoutMs, maxWaitMs);
    while (Date.now() < deadline) {
        const row = await readReport(fetchReport, deadline - Date.now());
        assertMatchingReport(row, expectedId);
        const remaining = deadline - Date.now();
        if (remaining <= 0) break;
        if (row.status !== 'Analyzing') return validateReport(row, expectedId);
        await new Promise(resolve => setTimeout(resolve, Math.min(2000, remaining)));
    }
    throw new SmokeError('Report analysis timed out');
}
