import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import { validateReport, waitForReport } from '../scripts/report-check.mjs';

const id = '00000000-0000-4000-8000-000000000548';
const other = '00000000-0000-4000-8000-000000000549';
const codes = ['D1', 'D2', 'D3', 'D4', 'D5', 'D6', 'D7', 'D8'];
const good = {
    ID: id, status: 'Analyzed',
    disciplines: codes.map((code, i) => ({
        code, sequence: i + 1, summary: `NT548 demo ${code} summary`, content: `Private text for ${code}`,
    })),
};

test('canonical digest ignores order, timestamps and extra fields without mutating the response', () => {
    const result = validateReport(good, id);
    assert.match(result.reportSha256, /^[0-9a-f]{64}$/);
    assert.deepEqual(result, { reportId: id, status: 'Analyzed', codes, reportSha256: result.reportSha256 });
    const reversed = good.disciplines.map(step => ({ modifiedAt: 'later', ...step })).reverse();
    assert.deepEqual(validateReport({ ...good, disciplines: reversed, createdAt: 'today' }, id), result);
    assert.equal(reversed[0].code, 'D8');
    for (const field of ['summary', 'content']) {
        const changed = structuredClone(good);
        changed.disciplines[2][field] += ' updated';
        assert.notEqual(validateReport(changed, id).reportSha256, result.reportSha256);
    }
});

test('valid non-fixture reports can also be captured', () => {
    const report = structuredClone(good);
    for (const step of report.disciplines) step.summary = 'Production report';
    assert.deepEqual(validateReport(report, id).codes, codes);
    report.disciplines[0].summary = 'Not generated. The model omitted this discipline.';
    assert.throws(() => validateReport(report, id));
});

test('rejects incomplete, repeated, wrongly numbered and empty disciplines', () => {
    const seven = good.disciplines.slice(0, 7);
    for (const disciplines of [null, seven, [...seven, good.disciplines[3]], [...good.disciplines, ...seven]]) {
        assert.throws(() => validateReport({ ...good, disciplines }, id));
    }
    for (const change of [
        { code: 'D7' }, { sequence: 7 }, { sequence: '8' }, { summary: ' ' }, { content: '\n' },
        { content: null }, { summary: 'NT548 demo D4' }, { summary: 'NT548 demo D80' }, { summary: 'Other' },
    ]) {
        const disciplines = [...seven, { ...good.disciplines[7], ...change }];
        assert.throws(() => validateReport({ ...good, disciplines }, id));
    }
});

test('wrong ID, Failed and unexpected statuses are terminal, including during polling', async () => {
    for (const change of [{ ID: other }, { ID: other, status: 'Analyzing' }, { status: 'Failed' }, { status: 'New' }]) {
        const row = { ...good, ...change };
        assert.throws(() => validateReport(row, id));
        let calls = 0;
        await assert.rejects(waitForReport(async () => { calls++; return row; }, id));
        assert.equal(calls, 1);
    }
    assert.throws(() => validateReport({ ...good, status: 'Analyzing' }, id));
});

const flush = () => new Promise(resolve => setImmediate(resolve));

test('polls Analyzing every two seconds until Analyzed', async t => {
    t.mock.timers.enable({ apis: ['Date', 'setTimeout'] });
    let calls = 0;
    const result = waitForReport(async () => ++calls === 1 ? { ID: id, status: 'Analyzing' } : good, id);
    await flush();
    t.mock.timers.tick(1999);
    await flush();
    assert.equal(calls, 1);
    t.mock.timers.tick(1);
    assert.deepEqual(await result, validateReport(good, id));
    assert.equal(calls, 2);
});

test('does not start another request at the deadline', async t => {
    t.mock.timers.enable({ apis: ['Date', 'setTimeout'] });
    let calls = 0;
    const done = assert.rejects(waitForReport(async () => {
        calls++;
        return { ID: id, status: 'Analyzing' };
    }, id, 2500), /timed out/i);
    await flush();
    t.mock.timers.tick(2000);
    await flush();
    t.mock.timers.tick(500);
    await done;
    assert.equal(calls, 2);
});

test('even a larger caller timeout never polls longer than two minutes', async t => {
    t.mock.timers.enable({ apis: ['Date', 'setTimeout'] });
    let calls = 0;
    const done = assert.rejects(waitForReport(async () => {
        calls++;
        return { ID: id, status: 'Analyzing' };
    }, id, 240000), /timed out/i);
    for (let i = 0; i < 60; i++) {
        await flush();
        t.mock.timers.tick(2000);
    }
    await done;
    assert.equal(calls, 60);
});

test('aborts stalled HTTP at six seconds or the remaining budget, whichever is shorter', async t => {
    t.mock.timers.enable({ apis: ['Date', 'setTimeout'] });
    for (const timeout of [120000, 350]) {
        let signal;
        const done = assert.rejects(waitForReport(s => {
            signal = s;
            return new Promise(() => {});
        }, id, timeout), /timed out/i);
        await flush();
        t.mock.timers.tick(Math.min(6000, timeout));
        await done;
        assert.equal(signal.aborted, true);
    }
});

// Run the actual CLI with fetch replaced in the child, without opening any sockets.
function smoke(env = {}, row = good, assemblyOnly = false) {
    const script = `
        const row = ${JSON.stringify(row)};
        globalThis.fetch = async (url, options) => {
            if (url.pathname === '/health/ready') return Response.json({ status: 'ready' });
            if (url.pathname.endsWith('/suggestDefectGroup')) {
                const { description } = JSON.parse(options.body);
                const defectGroup = ${assemblyOnly} ? 'assembly' : {
                    'Retaining clip missing from completed assembly': 'assembly',
                    'Shallow scratch across the painted door after polishing': 'surface',
                    'Bore diameter measured above the upper tolerance limit': 'dimensional',
                }[description];
                return Response.json({ defectGroup, modelVersion: '0123456789abcdef' });
            }
            if (url.pathname.endsWith('/Reports')) return Response.json({ value: [{ ID: row.ID }] });
            if (url.pathname.endsWith('/Reports(${id})')
                && url.searchParams.get('$select') === 'ID,status'
                && url.searchParams.get('$expand') === 'disciplines($select=code,sequence,summary,content)') {
                if (row === 503) return new Response(null, { status: 503 });
                if (row === null) return new Response('Private malformed response');
                return Response.json(row);
            }
            throw new Error('Unexpected request');
        };
        await import('./ops/scripts/smoke.mjs');
    `;
    const clean = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith('EIGHTD_')));
    const child = spawnSync(process.execPath, ['--input-type=module', '-e', script], {
        cwd: new URL('../../', import.meta.url), env: { ...clean, ...env }, encoding: 'utf8', timeout: 5000,
    });
    assert.ifError(child.error);
    assert.doesNotMatch(child.stdout + child.stderr, /Private/);
    return child;
}

test('ID probe captures a digest and enforces it on comparison', () => {
    const env = { EIGHTD_SMOKE_REPORT_ID: id, EIGHTD_SMOKE_MODEL: 'false' };
    const first = smoke(env);
    assert.equal(first.status, 0, first.stderr);
    const { durationMs, ...result } = JSON.parse(first.stdout);
    assert.ok(durationMs >= 0);
    assert.deepEqual(result, {
        status: 'passed', reportId: id, reportStatus: 'Analyzed', codes,
        reportSha256: validateReport(good, id).reportSha256,
    });
    assert.equal(smoke({ ...env, EIGHTD_EXPECTED_REPORT_SHA256: result.reportSha256 }).status, 0);
});

test('strict mode requires ID and version and cannot turn off predictions', () => {
    const strict = { EIGHTD_SMOKE_STRICT: 'true', EIGHTD_SMOKE_MODEL: 'false' };
    const version = { EIGHTD_EXPECTED_MODEL_VERSION: '0123456789abcdef' };
    const valid = { ...strict, ...version, EIGHTD_SMOKE_REPORT_ID: id };
    const first = smoke(valid);
    assert.equal(first.status, 0, first.stderr);
    const { durationMs, ...result } = JSON.parse(first.stdout);
    assert.ok(durationMs >= 0);
    assert.deepEqual(result, {
        status: 'passed', reportId: id, reportStatus: 'Analyzed', codes,
        reportSha256: validateReport(good, id).reportSha256, modelVersion: '0123456789abcdef',
    });
    assert.equal(smoke({ ...valid, EIGHTD_EXPECTED_REPORT_SHA256: result.reportSha256 }).status, 0);
    for (const env of [
        { ...strict, ...version },
        { ...strict, EIGHTD_SMOKE_REPORT_ID: id },
    ]) {
        const child = smoke(env);
        assert.equal(child.status, 1);
        assert.equal(JSON.parse(child.stderr).status, 'failed');
    }
    assert.equal(smoke(valid, good, true).status, 1);
});

test('CLI rejects invalid input, report failures and digest mismatches with safe diagnostics', () => {
    const env = { EIGHTD_SMOKE_REPORT_ID: id };
    for (const [vars, row, reason] of [
        [{ EIGHTD_SMOKE_REPORT_ID: '-'.repeat(36) }, good, /ID/i],
        [{ EIGHTD_EXPECTED_REPORT_SHA256: 'a'.repeat(64) }, good, /ID/i],
        [{ ...env, EIGHTD_EXPECTED_REPORT_SHA256: 'bad' }, good, /sha256|hash/i],
        [{ ...env, EIGHTD_EXPECTED_REPORT_SHA256: '0'.repeat(64) }, good, /sha256|hash/i],
        [env, { ...good, status: 'Failed' }, /Failed/],
        [env, 503, /returned HTTP 503/],
        [env, null, /JSON/i],
    ]) {
        const child = smoke(vars, row);
        assert.equal(child.status, 1);
        assert.equal(child.stdout, '');
        const error = JSON.parse(child.stderr);
        assert.equal(error.status, 'failed');
        assert.match(error.reason, reason);
    }
});

test('quick probe without ID still works with the primary prediction only', () => {
    const child = smoke({}, good, true);
    assert.equal(child.status, 0, child.stderr);
    const { durationMs, ...result } = JSON.parse(child.stdout);
    assert.deepEqual(result, { status: 'passed', reportId: id, modelVersion: '0123456789abcdef' });
});
