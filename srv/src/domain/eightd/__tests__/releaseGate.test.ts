import cds from '@sap/cds';
import { assertAnalysisAllowed, testAnalysisDelayMs } from '../releaseGate';
import { sweepStuckAnalyzing } from '../eightDRepository';
import { analyze, analyzeDownstreamReport } from '../eightDAnalyzer';
import { registerEightDHandlers } from '../../../services/eightDService';
import { buildDefectPayload } from '../../defectPayload';

// Keep CAP's request, root/nested transactions and CQN builders. Only stub the
// database driver, model settings and pipeline so no job can reach a real service.
jest.mock('../../../core/ai/globalModelConfig', () => ({ getGlobalModelConfig: jest.fn() }));
jest.mock('../eightDAnalyzer', () => ({
    analyze: jest.fn(() => new Promise(() => {})),
    analyzeDownstreamReport: jest.fn(() => new Promise(() => {})),
}));

const handlers: Record<string, (req: cds.Request) => Promise<unknown>> = {};
const reportID = '00000000-0000-4000-8000-000000000548';
const defect = {
    ID: 'defect', defectId: '8D-12345678', origin: 'Q3 - Internal Defect',
    symptomShortText: 'Burr on flange edge', status: 'Open', plant: '1010',
    materialId: 'MAT-123', foundDate: '2026-03-04', defectText: 'Burr on flange',
};
const payload = JSON.stringify(buildDefectPayload(defect));
const actions = ['analyzeFromJson', 'startEightD', 'reanalyze', 'reanalyzeDownstream'];
const flush = () => new Promise(resolve => setImmediate(resolve));
const gateQuery = /^SELECT closed FROM nt548_release_gate WHERE id = 1 FOR UPDATE$/i;

function stubDatabase(kind = 'postgres') {
    const run = jest.fn(async (query: any): Promise<any> => {
        if (typeof query === 'string') return [{ closed: false }];
        if (query.SELECT) {
            const entity = query.SELECT.from.ref[0];
            if (entity === 'cnma.proresolve.Defects') return defect;
            if (entity === 'cnma.proresolve.NumberRanges') return { currentValue: 100, prefix: '8D-', width: 8 };
            if (entity === 'cnma.proresolve.Reports' && query.SELECT.columns.length > 1) {
                return { ID: reportID, status: 'Analyzed', sourcePayload: payload };
            }
            return query.SELECT.one ? null : [];
        }
        return 1;
    });
    const db = Object.assign(new cds.Service('stub-db', undefined, { kind, impl: '' }), {
        run, commit: jest.fn(async () => {}), rollback: jest.fn(async () => {}),
    });
    Object.assign(cds, { db });
    return db;
}

function request(action: string) {
    const req = new cds.Request({ event: action, data: {
        payload: JSON.stringify({ ...buildDefectPayload(defect), notificationId: undefined }),
        defectID: defect.defectId, reportID,
    } });
    const root = new cds.Service('EightDService').tx(req);
    return { req, root, invoke: () => handlers[action](req) };
}

const originalDb = cds.db;
let db: ReturnType<typeof stubDatabase>;
beforeAll(() => {
    registerEightDHandlers({
        on: (name: string, handler: typeof handlers[string]) => { handlers[name] = handler; },
        before: jest.fn(), after: jest.fn(), prepend: jest.fn(),
    });
});
beforeEach(() => {
    jest.replaceProperty(process, 'env', {
        ...process.env, NT548_RELEASE_GATE: 'true', MOCK_LLM: 'true', NT548_TEST_ANALYSIS_DELAY_MS: '0',
    });
    db = stubDatabase();
});
afterEach(() => {
    jest.useRealTimers();
    jest.restoreAllMocks();
    jest.clearAllMocks();
    Object.assign(cds, { db: originalDb });
});

describe('PostgreSQL admission', () => {
    it('takes a row lock on the supplied transaction without committing it', async () => {
        await assertAnalysisAllowed(db);
        expect(db.run).toHaveBeenCalledWith(expect.stringMatching(gateQuery));
        expect(db.commit).not.toHaveBeenCalled();
    });

    it.each([[], [null], [{ closed: null }], [{ closed: 'false' }], [{ closed: false }, { closed: false }]])(
        'fails closed on a missing or malformed singleton %#', async (...rows) => {
            db.run.mockResolvedValueOnce(rows);
            await expect(assertAnalysisAllowed(db)).rejects.toMatchObject({ status: 503, code: 'ANALYSIS_GATE_UNAVAILABLE' });
        },
    );

    it.each(['relation nt548_release_gate does not exist', 'connection refused'])(
        'fails closed when the driver reports %s', async message => {
            db.run.mockRejectedValueOnce(new Error(message));
            await expect(assertAnalysisAllowed(db)).rejects.toMatchObject({
                status: 503, code: 'ANALYSIS_GATE_UNAVAILABLE', message: expect.not.stringContaining(message),
            });
        },
    );

    it('leaves in-flight reports untouched when another pod starts', async () => {
        expect(await sweepStuckAnalyzing()).toBe(0);
        expect(db.run).not.toHaveBeenCalled();
    });

    it.each([['sqlite', 'true'], ['hana', 'true'], ['postgres', 'false'], ['postgres', '1']])(
        'keeps normal admission and startup cleanup on %s with flag %s', async (kind, enabled) => {
            process.env.NT548_RELEASE_GATE = enabled;
            process.env.NT548_TEST_ANALYSIS_DELAY_MS = '15000';
            const local = stubDatabase(kind);
            await assertAnalysisAllowed(local);
            expect(local.run).not.toHaveBeenCalled();
            expect(testAnalysisDelayMs()).toBe(0);
            local.run.mockResolvedValueOnce([{ ID: reportID }]);
            expect(await sweepStuckAnalyzing()).toBe(1);
            expect(local.run.mock.calls[1][0].UPDATE.data.status).toBe('Failed');
        },
    );

    it('bounds delay to the mock deployment only', () => {
        for (const [value, expected] of [['15000', 15000], ['99999', 30000], ['-1', 0], ['5s', 0], ['1.2', 0]]) {
            process.env.NT548_TEST_ANALYSIS_DELAY_MS = String(value);
            expect(testAnalysisDelayMs()).toBe(expected);
        }
        process.env.NT548_TEST_ANALYSIS_DELAY_MS = '15000';
        process.env.MOCK_LLM = 'false';
        expect(testAnalysisDelayMs()).toBe(0);
    });
});

describe.each(actions)('%s', action => {
    const pipeline = action === 'reanalyzeDownstream' ? analyzeDownstreamReport : analyze;

    it('rejects before writes and cannot reopen a gate owned by another run', async () => {
        const { req, root, invoke } = request(action);
        req.data.owner_run = 'other-run';
        req.data.closed = false;
        db.run.mockResolvedValueOnce([{ closed: true, owner_run: 'release-1' }]);
        await expect(invoke()).rejects.toMatchObject({
            status: 503, code: 'ANALYSIS_DRAINING', message: expect.stringMatching(/retry/i),
        });
        await root.rollback();
        expect(db.run).toHaveBeenCalledTimes(1);
        expect(db.run).toHaveBeenCalledWith(expect.stringMatching(gateQuery));
        expect(pipeline).not.toHaveBeenCalled();
    });

    it('locks and writes Analyzing in the same request transaction, then starts after commit', async () => {
        const { req, root, invoke } = request(action);
        const result = await invoke();
        expect(typeof result).toBe('string');
        expect(db.run.mock.calls[0][0]).toMatch(gateQuery);
        const writes = db.run.mock.calls.map(([q]) => q.INSERT?.entries[0] ?? q.UPDATE?.data);
        expect(writes).toContainEqual(expect.objectContaining({ status: 'Analyzing' }));
        for (const context of db.run.mock.contexts) expect(context).toBe(cds.tx(req));
        await flush();
        expect(pipeline).not.toHaveBeenCalled();
        await root.commit();
        expect(db.commit).toHaveBeenCalledTimes(1);
        await flush();
        expect(pipeline).toHaveBeenCalledTimes(1);
    });

    it('keeps the SQLite path free of gate SQL and test delays', async () => {
        const local = stubDatabase('sqlite');
        process.env.NT548_TEST_ANALYSIS_DELAY_MS = '15000';
        const { root, invoke } = request(action);
        expect(typeof await invoke()).toBe('string');
        await root.commit();
        await flush();
        expect(local.run.mock.calls.every(([query]) => typeof query !== 'string')).toBe(true);
        expect(pipeline).toHaveBeenCalledTimes(1);
    });

    it('never starts after rollback or a failed commit', async () => {
        const first = request(action);
        await first.invoke();
        await first.root.rollback();
        const second = request(action);
        await second.invoke();
        db.commit.mockRejectedValueOnce(new Error('commit failed'));
        await expect(second.root.commit()).rejects.toThrow('commit failed');
        await flush();
        expect(pipeline).not.toHaveBeenCalled();
    });
});

it('waits for the lock before allocating a number when close wins the race', async () => {
    let grantLock!: (rows: { closed: boolean }[]) => void;
    db.run.mockImplementationOnce(() => new Promise(resolve => { grantLock = resolve; }));
    const { root, invoke } = request('analyzeFromJson');
    const pending = invoke();
    await flush();
    expect(db.run).toHaveBeenCalledTimes(1);
    grantLock([{ closed: true }]);
    await expect(pending).rejects.toMatchObject({ status: 503, code: 'ANALYSIS_DRAINING' });
    await root.rollback();
    expect(db.run).toHaveBeenCalledTimes(1);
});

it.each(['reanalyze', 'reanalyzeDownstream'])('blocks an overlapping %s before deleting or changing steps', async action => {
    db.run.mockResolvedValueOnce([{ closed: false }])
        .mockResolvedValueOnce({ ID: reportID, status: 'Analyzing', sourcePayload: payload });
    const { root, invoke } = request(action);
    expect(await invoke()).toMatchObject({ code: 409 });
    await root.rollback();
    expect(db.run).toHaveBeenCalledTimes(2);
});

it.each(['reanalyze', 'reanalyzeDownstream'])('does not launch %s if the report changed before the write', async action => {
    db.run.mockResolvedValueOnce([{ closed: false }])
        .mockResolvedValueOnce({ ID: reportID, status: 'Analyzed', sourcePayload: payload })
        .mockResolvedValueOnce(0);
    const { root, invoke } = request(action);
    expect(await invoke()).toMatchObject({ code: 409 });
    expect(db.run.mock.calls[2][0].UPDATE.where).toContainEqual({ val: 'Analyzed' });
    await root.rollback();
    expect(db.run).toHaveBeenCalledTimes(3);
});

it('starts the mock delay only after the transaction has committed', async () => {
    jest.useFakeTimers();
    process.env.NT548_TEST_ANALYSIS_DELAY_MS = '15000';
    const { root, invoke } = request('reanalyze');
    await invoke();
    jest.advanceTimersByTime(15000);
    await root.commit();
    jest.advanceTimersByTime(14999);
    expect(analyze).not.toHaveBeenCalled();
    jest.advanceTimersByTime(1);
    expect(analyze).toHaveBeenCalledTimes(1);
});
