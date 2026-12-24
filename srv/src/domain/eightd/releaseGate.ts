import cds from '@sap/cds';

export function releaseGateEnabled(): boolean {
    return process.env.NT548_RELEASE_GATE === 'true'
        && (cds.db?.kind ?? cds.env.requires.db?.kind) === 'postgres';
}

function unavailable(cause?: unknown): Error {
    return Object.assign(new Error('Analysis admission is unavailable. Please retry later.', { cause }), {
        status: 503, code: 'ANALYSIS_GATE_UNAVAILABLE',
    });
}

/**
 * The deploy helper locks the same singleton to close admission. Hold this lock
 * until CAP commits Analyzing or rolls back the entire action. Only the helper
 * may change the gate or its owner, never an API request.
 */
export async function assertAnalysisAllowed(tx: Pick<cds.Transaction, 'run'>): Promise<void> {
    if (!releaseGateEnabled()) return;

    let rows;
    try {
        rows = await tx.run('SELECT closed FROM nt548_release_gate WHERE id = 1 FOR UPDATE');
    } catch (cause) {
        throw unavailable(cause);
    }
    if (!Array.isArray(rows) || rows.length !== 1 || typeof rows[0]?.closed !== 'boolean') {
        throw unavailable();
    }
    if (rows[0].closed) {
        throw Object.assign(new Error('Analysis is paused for deployment. Please retry later.'), {
            status: 503, code: 'ANALYSIS_DRAINING',
        });
    }
}

export function testAnalysisDelayMs(): number {
    if (!releaseGateEnabled() || process.env.MOCK_LLM !== 'true') return 0;
    const delay = Number(process.env.NT548_TEST_ANALYSIS_DELAY_MS);
    return Number.isSafeInteger(delay) && delay > 0 ? Math.min(delay, 30_000) : 0;
}
