import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';
import { validateReport, waitForReport } from '../scripts/report-check.mjs';

// R2 real PostgreSQL 16 concurrency & drain integration test.
// Opt-in only: requires a running Compose stack built from the TV2+TV1 branch
// with NT548_RELEASE_GATE=true and NT548_TEST_ANALYSIS_DELAY_MS>0 (e.g., 15000).
//
// Env:
//   DRAIN_TEST_URL              (default http://127.0.0.1:8088)
//   DRAIN_COMPOSE_PROJECT       (default eightd-nt548-improved)
//   DRAIN_COMPOSE_ENV           (default .env.nt548.local)
//   DRAIN_COMPOSE_FILE          (default compose.nt548.yml)
//   DRAIN_BASH                  (default D:\Git\bin\bash.exe on win32, bash otherwise)

const repoRoot = resolve(import.meta.dirname, '../..');
const baseUrl = process.env.DRAIN_TEST_URL ?? 'http://127.0.0.1:8088';
const composeProject = process.env.DRAIN_COMPOSE_PROJECT ?? 'eightd-nt548-improved';
const composeEnv = process.env.DRAIN_COMPOSE_ENV ?? resolve(repoRoot, '.env.nt548.local');
const composeFile = process.env.DRAIN_COMPOSE_FILE ?? resolve(repoRoot, 'compose.nt548.yml');
const gateScript = resolve(repoRoot, 'ops/scripts/academy-gate.sh');
const bashBin = process.env.DRAIN_BASH ?? (process.platform === 'win32' ? 'D:\\Git\\bin\\bash.exe' : 'bash');
const apiBase = '/api/cnma/EIGHTD_SRV';

function runGate(args, extraEnv = {}) {
    const res = spawnSync(bashBin, [gateScript.replace(/\\/g, '/'), ...args], {
        cwd: repoRoot,
        encoding: 'utf8',
        env: {
            ...process.env,
            GATE_MODE: 'compose',
            GATE_COMPOSE_PROJECT: composeProject,
            GATE_COMPOSE_ENV: composeEnv.replace(/\\/g, '/'),
            GATE_COMPOSE_FILE: composeFile.replace(/\\/g, '/'),
            GATE_POLL_SECONDS: '1',
            ...extraEnv,
        },
    });
    return res;
}

function queryReportCount() {
    const args = ['-p', composeProject, '--env-file', composeEnv, '-f', composeFile,
        'exec', '-T', 'postgres', 'psql', '-X', '-U', 'eightd', '-d', 'eightd_demo',
        '-At', '-c', 'SELECT count(*) FROM cnma_proresolve_reports;'];
    const res = spawnSync('docker', ['compose', ...args], { encoding: 'utf8' });
    assert.equal(res.status, 0, res.stderr);
    return Number(res.stdout.trim());
}

async function fetchJson(path, options = {}) {
    const res = await fetch(new URL(path, baseUrl), {
        signal: options.signal ?? AbortSignal.timeout(15000),
        ...options,
    });
    const text = await res.text();
    let json = null;
    try { json = JSON.parse(text); } catch { /* leave null */ }
    return { status: res.status, json, text };
}

test('real PostgreSQL gate: 20 concurrent submissions racing with close/wait/open', { timeout: 240_000 }, async () => {
    const runId = 'drain-it-' + Date.now();
    // Ensure clean open state before starting
    const statusInit = runGate(['status']);
    assert.equal(statusInit.status, 0, statusInit.stderr);
    const initObj = JSON.parse(statusInit.stdout.trim());
    assert.equal(initObj.closed, false, 'gate must start open');
    assert.equal(initObj.analyzingCount, 0, 'no analyzing reports before test');

    const payload = JSON.parse(await readFile(resolve(repoRoot, 'test-case-valid-sample.json'), 'utf8'));
    delete payload.notificationId;
    const countBefore = queryReportCount();

    const submitOne = async (idx) => {
        const res = await fetchJson(apiBase + '/analyzeFromJson', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                payload: JSON.stringify(payload),
                title: `NT548 drain race ${runId} #${idx}`,
            }),
        });
        return { idx, ...res };
    };

    try {
        // Fire 20 requests concurrently while closing the gate midway (after brief stagger).
        const promises = [];
        let closeResult;
        for (let i = 0; i < 10; i++) promises.push(submitOne(i));
        await new Promise((r) => setTimeout(r, 40));
        closeResult = runGate(['close', runId]);
        assert.equal(closeResult.status, 0, closeResult.stderr);
        for (let i = 10; i < 20; i++) promises.push(submitOne(i));

        const results = await Promise.all(promises);
        const accepted = [];
        const rejected = [];
        for (const r of results) {
            if (r.status === 200 || r.status === 201) {
                const id = r.json?.value;
                assert.match(id ?? '', /^[0-9a-f-]{36}$/i, `unexpected accepted body: ${r.text}`);
                accepted.push(id);
            } else {
                assert.equal(r.status, 503, `unexpected non-503 rejection on req #${r.idx}: HTTP ${r.status} ${r.text}`);
                assert.equal(r.json?.error?.code, 'ANALYSIS_DRAINING', `expected ANALYSIS_DRAINING: ${r.text}`);
                rejected.push(r.idx);
            }
        }
        assert.ok(rejected.length > 0, `expected at least one ANALYSIS_DRAINING rejection among 20 concurrent calls (accepted=${accepted.length})`);

        // While gate is closed: read, health, and defect group suggestion MUST still serve!
        const health = await fetchJson('/health/ready');
        assert.equal(health.status, 200);
        const list = await fetchJson(apiBase + '/Reports?$top=1&$select=ID');
        assert.equal(list.status, 200);
        const suggest = await fetchJson(apiBase + '/suggestDefectGroup', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ description: 'Retaining clip missing from completed assembly' }),
        });
        assert.equal(suggest.status, 200);
        assert.equal(suggest.json?.defectGroup, 'assembly');

        // Confirm DB count delta matches accepted count EXACTLY (zero ghost reports).
        const countAfterRace = queryReportCount();
        assert.equal(countAfterRace - countBefore, accepted.length,
            `DB row delta (${countAfterRace - countBefore}) != accepted count (${accepted.length})`);

        // Short timeout must fail cleanly while jobs are still analyzing when test delay >= 3s.
        if (accepted.length > 0) {
            const shortWait = runGate(['wait', runId, '1']);
            const configuredDelay = Number(process.env.NT548_TEST_ANALYSIS_DELAY_MS ?? '0');
            if (configuredDelay >= 3000) {
                assert.notEqual(shortWait.status, 0, 'expected drain timeout while delayed analysis jobs are still running');
            }
            if (shortWait.status !== 0) {
                const midStatus = JSON.parse(runGate(['status']).stdout.trim());
                assert.equal(midStatus.closed, true, 'gate must remain closed after drain timeout');
            }
        }

        // Wait for all accepted jobs to drain completely.
        const drained = runGate(['wait', runId, '180']);
        assert.equal(drained.status, 0, drained.stderr + drained.stdout);

        // Verify EVERY accepted report completed with Analyzed + unique D1-D8.
        for (const id of accepted) {
            const path = `${apiBase}/Reports(${id})?$select=ID,status&$expand=disciplines($select=code,sequence,summary,content)`;
            const checked = await waitForReport(async (signal) => {
                const resp = await fetchJson(path, { signal });
                assert.equal(resp.status, 200, `failed reading report ${id}`);
                return resp.json;
            }, id, 30_000);
            assert.deepEqual(checked.codes, ['D1', 'D2', 'D3', 'D4', 'D5', 'D6', 'D7', 'D8']);
            const recheck = validateReport({
                ID: checked.reportId,
                status: checked.status,
                disciplines: checked.codes.map((c, idx) => ({ code: c, sequence: idx + 1, summary: 's', content: 'c' })),
            }, id);
            assert.equal(recheck.status, 'Analyzed');
        }

        // Reopen gate and confirm a fresh submission succeeds.
        const opened = runGate(['open', runId]);
        assert.equal(opened.status, 0, opened.stderr);
        const afterOpen = await submitOne(99);
        assert.ok(afterOpen.status === 200 || afterOpen.status === 201, `expected success after reopen, got ${afterOpen.status}: ${afterOpen.text}`);
        console.log(JSON.stringify({
            runId,
            acceptedCount: accepted.length,
            rejectedCount: rejected.length,
            reopenedReportId: afterOpen.json?.value,
            dbDeltaVerified: true,
        }));
    } finally {
        runGate(['open', runId]);
    }
});
