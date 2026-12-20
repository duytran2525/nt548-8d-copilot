import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';

const repoRoot = resolve(import.meta.dirname, '../..');
const releaseScript = resolve(repoRoot, 'ops/scripts/release-academy.sh');
const bashBin = process.platform === 'win32' ? 'D:\\Git\\bin\\bash.exe' : 'bash';

function setupSandbox(options = {}) {
    const dir = mkdtempSync(join(tmpdir(), 'nt548-release-flow-'));
    const gitops = join(dir, 'gitops');
    const manifests = join(dir, 'manifests');
    const artifacts = join(dir, 'artifacts');
    const mockBin = join(dir, 'bin');
    const logFile = join(dir, 'events.log');
    const nodeExec = join(dir, 'mock-node');

    for (const d of [gitops, join(gitops, 'ops/k8s'), manifests, artifacts, mockBin]) {
        mkdirSync(d, { recursive: true });
    }

    const run = (cmd, args, cwd = dir) => {
        const res = spawnSync(cmd, args, { cwd, encoding: 'utf8' });
        assert.equal(res.status, 0, `${cmd} ${args.join(' ')} failed: ${res.stderr}`);
        return res.stdout.trim();
    };

    run('git', ['init', '--initial-branch=gitops-demo'], gitops);
    run('git', ['config', 'user.name', 'Test'], gitops);
    run('git', ['config', 'user.email', 'test@eightd.local'], gitops);

    const oldModel = '7fa79ce491a8da1b';
    const newModel = '1111222233334444';
    const oldSha = 'a'.repeat(40);
    const newSha = 'b'.repeat(40);
    const reportId = '11111111-2222-3333-4444-555555555555';
    const reportHash = 'c'.repeat(64);

    if (!options.noInitialCommit) {
        writeFileSync(join(gitops, 'ops/k8s/kustomization.yaml'), JSON.stringify({
            apiVersion: 'kustomize.config.k8s.io/v1beta1',
            kind: 'Kustomization',
            namespace: 'eightd-demo',
            images: [],
        }, null, 2));
        if (!options.noReleaseJson) {
            writeFileSync(join(gitops, 'ops/k8s/release.json'), JSON.stringify({
                appSha: oldSha,
                modelVersion: oldModel,
                modelSha256: oldModel.padEnd(64, '0'),
                images: {},
                imageIds: {},
                imageDigests: {},
            }, null, 2));
        }
        run('git', ['add', '.'], gitops);
        run('git', ['commit', '-m', 'Initial good baseline'], gitops);
    }

    const oldRevision = options.noInitialCommit ? '' : run('git', ['rev-parse', 'HEAD'], gitops);

    // Prepare candidate manifests inside a git repo so GitOps-Source SHA works.
    run('git', ['init', '--initial-branch=gitops-demo'], manifests);
    run('git', ['config', 'user.name', 'Test'], manifests);
    run('git', ['config', 'user.email', 'test@eightd.local'], manifests);
    writeFileSync(join(manifests, 'kustomization.yaml'), JSON.stringify({
        apiVersion: 'kustomize.config.k8s.io/v1beta1',
        kind: 'Kustomization',
        namespace: 'eightd-demo',
        images: [],
    }, null, 2));
    run('git', ['add', '.'], manifests);
    run('git', ['commit', '-m', 'Candidate manifests'], manifests);

    // Prepare artifact bundle
    const refs = [
        'eightd-frontend:verified-' + '1'.repeat(12),
        'eightd-backend:verified-' + '2'.repeat(12),
        'eightd-model:verified-' + '3'.repeat(12),
    ];
    writeFileSync(join(artifacts, 'images.txt'), refs.join('\n') + '\n');
    writeFileSync(join(artifacts, 'image-ids.json'), JSON.stringify({
        frontend: 'sha256:' + '1'.repeat(64),
        backend: 'sha256:' + '2'.repeat(64),
        model: 'sha256:' + '3'.repeat(64),
    }));
    writeFileSync(join(artifacts, 'model-metrics.json'), JSON.stringify({
        passed: true,
        threshold: 0.7,
        f1_macro: 1.0,
        model_sha256: newModel.padEnd(64, '0'),
        model_version: newModel,
    }));
    writeFileSync(join(artifacts, 'nt548-registry-digests.txt'), [
        `ghcr.io/example/repo/eightd-frontend@sha256:${'1'.repeat(64)}`,
        `ghcr.io/example/repo/eightd-backend@sha256:${'2'.repeat(64)}`,
        `ghcr.io/example/repo/eightd-model@sha256:${'3'.repeat(64)}`,
    ].join('\n') + '\n');
    for (const svc of ['frontend', 'backend', 'model']) {
        writeFileSync(join(artifacts, `${svc}.tar.gz`), '');
    }

    const logPosix = logFile.replace(/\\/g, '/');
    const gitopsPosix = gitops.replace(/\\/g, '/');

    writeFileSync(join(mockBin, 'gzip'), `#!/usr/bin/env bash\nprintf 'mock-image'\n`);
    writeFileSync(join(mockBin, 'flock'), `#!/usr/bin/env bash\nexit 0\n`);
    writeFileSync(join(mockBin, 'rsync'), `#!/usr/bin/env bash
set -euo pipefail
if [[ "\${MOCK_RSYNC_FAIL:-0}" == "1" ]]; then
    echo "simulated rsync failure" >&2
    exit 1
fi
src="\${@: -2:1}"
dst="\${@: -1}"
mkdir -p "$dst"
cp -f "$src"/* "$dst"/
`);
    writeFileSync(join(mockBin, 'sudo'), `#!/usr/bin/env bash
set -euo pipefail
shift # drop -n
exec "$@"
`);
    writeFileSync(nodeExec, `#!/usr/bin/env bash
set -euo pipefail
cmd="$1"
shift || true
case "$cmd" in
    import)
        cat >/dev/null
        echo "import" >> "${logPosix}"
        ;;
    gate)
        sub="$1"
        run_id="\${2:-}"
        echo "gate:$sub\${run_id:+:$run_id}" >> "${logPosix}"
        if [[ "$sub" == "status" ]]; then
            if [[ "\${MOCK_GATE_STATUS_FAIL:-0}" == "1" ]]; then
                echo "release gate table missing or DB unavailable" >&2
                exit 1
            fi
            echo '{"closed":false,"ownerRun":null,"analyzingCount":0}'
            exit 0
        fi
        if [[ "$sub" == "wait" && "\${MOCK_WAIT_FAIL:-0}" == "1" ]]; then
            echo "drain timeout" >&2
            exit 1
        fi
        ;;
    verify)
        rev="$1"
        shift || true
        echo "verify:$rev:$*" >> "${logPosix}"
        if [[ "\${MOCK_VERIFY_OLD_FAIL_AFTER_CLOSE:-0}" == "1" && "$rev" == "${oldRevision}" ]]; then
            if grep -q '^gate:close:' "${logPosix}"; then
                echo "old revision unhealthy during abort" >&2
                exit 1
            fi
        fi
        if [[ "\${MOCK_VERIFY_NEW_503:-0}" == "1" && "$rev" != "${oldRevision}" ]]; then
            if [[ ! -f "${gitopsPosix}/.seen-bad" ]]; then
                touch "${gitopsPosix}/.seen-bad"
                echo "simulated /api/cnma/EIGHTD_SRV/Reports(${reportId}) returned HTTP 503" >&2
                exit 1
            fi
        fi
        if [[ "\${MOCK_WRONG_ENDPOINT_503:-0}" == "1" && "$rev" != "${oldRevision}" ]]; then
            if [[ ! -f "${gitopsPosix}/.seen-bad" ]]; then
                touch "${gitopsPosix}/.seen-bad"
                echo "simulated /health returned HTTP 503" >&2
                exit 1
            fi
        fi
        if [[ "\${MOCK_CONCURRENT_COMMIT:-0}" == "1" && "$rev" != "${oldRevision}" ]]; then
            (cd "${gitopsPosix}" && echo "x" > drift.txt && git add drift.txt && git -c user.name=Other -c user.email=o@local commit -m "concurrent" >/dev/null)
            echo "simulated /api/cnma/EIGHTD_SRV/Reports(${reportId}) returned HTTP 503" >&2
            exit 1
        fi
        if [[ "\${MOCK_VERIFY_RESTORED_FAIL:-0}" == "1" && "$rev" != "${oldRevision}" ]]; then
            echo "unexpected model version mismatch" >&2
            exit 1
        fi
        echo '{"status":"passed","reportId":"${reportId}","reportSha256":"${reportHash}","modelVersion":"${newModel}"}'
        ;;
    *)
        echo "unexpected academy-node command: $cmd" >&2
        exit 2
        ;;
esac
`);
    writeFileSync(join(mockBin, 'node'), `#!/usr/bin/env bash
set -euo pipefail
script="$1"
shift || true
if [[ "$script" == *set-release.mjs ]]; then
    if [[ "\${MOCK_SET_RELEASE_FAIL:-0}" == "1" ]]; then
        echo "simulated set-release metadata failure" >&2
        exit 1
    fi
    kpath="$1"
    echo "set-release" >> "${logPosix}"
    cat >"$(dirname "$kpath")/release.json" <<JSON
{"appSha":"${newSha}","modelVersion":"${newModel}","modelSha256":"${newModel.padEnd(64, '0')}","images":{},"imageIds":{},"imageDigests":{}}
JSON
    exit 0
fi
exec node "$script" "$@"
`);
    if (options.failGitCommit) {
        writeFileSync(join(gitops, '.git/hooks/pre-commit'), '#!/usr/bin/env bash\necho "simulated pre-commit failure" >&2\nexit 1\n');
        chmodSync(join(gitops, '.git/hooks/pre-commit'), 0o755);
    }

    for (const f of ['gzip', 'flock', 'rsync', 'sudo', 'node']) {
        chmodSync(join(mockBin, f), 0o755);
    }
    chmodSync(nodeExec, 0o755);

    const runRelease = (extraEnv = {}) => {
        const mockBinPosix = mockBin.replace(/\\/g, '/').replace(/^([A-Za-z]):/, (_, d) => `/${d.toLowerCase()}`);
        const env = {
            ...process.env,
            GITHUB_SHA: newSha,
            GITHUB_RUN_ID: 'run-test-01',
            GITOPS_DIR: gitops.replace(/\\/g, '/'),
            ACADEMY_NODE: nodeExec.replace(/\\/g, '/'),
            GITOPS_MANIFESTS: manifests.replace(/\\/g, '/'),
            EIGHTD_RELEASE_ARTIFACT_DIR: artifacts.replace(/\\/g, '/'),
            EIGHTD_SMOKE_REPORT_ID: reportId,
            EIGHTD_EXPECTED_REPORT_SHA256: reportHash,
            RELEASE_MODE: 'upgrade',
            SIMULATE_FAULT: 'false',
            ...extraEnv,
        };
        return spawnSync(
            bashBin,
            ['-c', 'export PATH="$1:$PATH"; shift; exec bash "$@"', '_', mockBinPosix, releaseScript.replace(/\\/g, '/'), artifacts.replace(/\\/g, '/')],
            { cwd: repoRoot, env, encoding: 'utf8' },
        );
    };

    const readEvents = () => {
        try {
            return readFileSync(logFile, 'utf8').trim().split(/\r?\n/).filter(Boolean);
        } catch {
            return [];
        }
    };

    return { dir, gitops, oldRevision, oldModel, newModel, reportId, reportHash, runRelease, readEvents, cleanup: () => rmSync(dir, { recursive: true, force: true }) };
}

test('happy path follows verify-old -> close -> wait -> commit -> verify-new -> open', () => {
    const sb = setupSandbox();
    try {
        const res = sb.runRelease();
        assert.equal(res.status, 0, res.stderr + res.stdout);
        const events = sb.readEvents();
        const gateStatusIdx = events.indexOf('gate:status');
        const verifyOldIdx = events.findIndex((e) => e.startsWith(`verify:${sb.oldRevision}:`));
        const closeIdx = events.indexOf('gate:close:run-test-01');
        const waitIdx = events.indexOf('gate:wait:run-test-01');
        const setRelIdx = events.indexOf('set-release');
        const verifyNewIdx = events.findIndex((e) => e.startsWith('verify:') && !e.startsWith(`verify:${sb.oldRevision}:`));
        const openIdx = events.indexOf('gate:open:run-test-01');

        assert.ok(gateStatusIdx >= 0, 'must check gate status before upgrade');
        assert.ok(verifyOldIdx > gateStatusIdx, 'must verify old revision strictly');
        assert.match(events[verifyOldIdx], new RegExp(`${sb.reportId}.*${sb.reportHash}.*${sb.oldModel}`));
        assert.ok(closeIdx > verifyOldIdx, 'must close gate after verifying old');
        assert.ok(waitIdx > closeIdx, 'must wait for analyzing reports after close');
        assert.ok(setRelIdx > waitIdx, 'must write/commit candidate only after drain');
        assert.ok(verifyNewIdx > setRelIdx, 'must verify candidate after commit');
        assert.match(events[verifyNewIdx], new RegExp(`${sb.reportId}.*${sb.reportHash}.*${sb.newModel}`));
        assert.ok(openIdx > verifyNewIdx, 'must reopen gate only after candidate verified');
    } finally {
        sb.cleanup();
    }
});

test('bootstrap mode initializes empty repo without gate close and verifies model + gate status', () => {
    const sb = setupSandbox({ noInitialCommit: true });
    try {
        const res = sb.runRelease({
            RELEASE_MODE: 'bootstrap',
            EIGHTD_SMOKE_REPORT_ID: '',
            EIGHTD_EXPECTED_REPORT_SHA256: '',
        });
        assert.equal(res.status, 0, res.stderr + res.stdout);
        const events = sb.readEvents();
        assert.ok(!events.some((e) => e.startsWith('gate:close:')), 'bootstrap must not call gate close');
        const verifyIdx = events.findIndex((e) => e.startsWith('verify:'));
        assert.ok(verifyIdx >= 0, 'bootstrap must verify candidate with modelVersion');
        assert.match(events[verifyIdx], new RegExp(sb.newModel));
        assert.ok(events.indexOf('gate:status') > verifyIdx, 'bootstrap must confirm gate initialized');
    } finally {
        sb.cleanup();
    }
});

test('bootstrap rejects simulate_fault and rejects non-empty GitOps repo', () => {
    const sbEmpty = setupSandbox({ noInitialCommit: true });
    try {
        const res = sbEmpty.runRelease({ RELEASE_MODE: 'bootstrap', SIMULATE_FAULT: 'true' });
        assert.notEqual(res.status, 0);
    } finally {
        sbEmpty.cleanup();
    }
    const sbNonEmpty = setupSandbox();
    try {
        const res = sbNonEmpty.runRelease({ RELEASE_MODE: 'bootstrap' });
        assert.notEqual(res.status, 0);
    } finally {
        sbNonEmpty.cleanup();
    }
});

test('upgrade fails closed on empty repo, missing release.json, missing gate, or missing strict inputs', () => {
    const sbEmpty = setupSandbox({ noInitialCommit: true });
    try {
        assert.notEqual(sbEmpty.runRelease().status, 0, 'upgrade must reject empty repo');
    } finally {
        sbEmpty.cleanup();
    }
    const sbNoRel = setupSandbox({ noReleaseJson: true });
    try {
        assert.notEqual(sbNoRel.runRelease().status, 0, 'upgrade must reject baseline without release.json');
    } finally {
        sbNoRel.cleanup();
    }
    const sb = setupSandbox();
    try {
        assert.notEqual(sb.runRelease({ MOCK_GATE_STATUS_FAIL: '1' }).status, 0, 'upgrade must fail closed if gate missing');
        assert.notEqual(sb.runRelease({ EIGHTD_SMOKE_REPORT_ID: '' }).status, 0, 'upgrade must require report ID');
        assert.notEqual(sb.runRelease({ EIGHTD_EXPECTED_REPORT_SHA256: '' }).status, 0, 'upgrade must require report hash');
        assert.deepEqual(sb.readEvents().filter((e) => e.startsWith('gate:close:')), [], 'must never close gate on invalid pre-flight');
    } finally {
        sb.cleanup();
    }
});

for (const [label, extraEnv, hookOpts] of [
    ['drain timeout', { MOCK_WAIT_FAIL: '1' }, {}],
    ['rsync failure', { MOCK_RSYNC_FAIL: '1' }, {}],
    ['set-release metadata failure', { MOCK_SET_RELEASE_FAIL: '1' }, {}],
    ['git commit failure', {}, { failGitCommit: true }],
]) {
    test(`pre-commit ${label} preserves HEAD, re-verifies old revision, and reopens gate`, () => {
        const sb = setupSandbox(hookOpts);
        try {
            const res = sb.runRelease(extraEnv);
            assert.notEqual(res.status, 0);
            const events = sb.readEvents();
            assert.ok(events.includes('gate:close:run-test-01'));
            const verifiesOld = events.filter((e) => e.startsWith(`verify:${sb.oldRevision}:`));
            assert.equal(verifiesOld.length, 2, 'must re-verify old revision before reopening gate');
            assert.ok(events.includes('gate:open:run-test-01'), 'must reopen gate after safe pre-commit abort');
            const head = spawnSync('git', ['-C', sb.gitops, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).stdout.trim();
            assert.equal(head, sb.oldRevision, 'HEAD must remain at old revision');
        } finally {
            sb.cleanup();
        }
    });
}

test('pre-commit failure keeps gate closed if old revision re-verify fails', () => {
    const sb = setupSandbox();
    try {
        const res = sb.runRelease({ MOCK_WAIT_FAIL: '1', MOCK_VERIFY_OLD_FAIL_AFTER_CLOSE: '1' });
        assert.notEqual(res.status, 0);
        const events = sb.readEvents();
        assert.ok(events.includes('gate:close:run-test-01'));
        assert.ok(!events.includes('gate:open:run-test-01'), 'must keep gate closed if old revision unhealthy');
    } finally {
        sb.cleanup();
    }
});

test('controlled Reports API HTTP 503 fault reverts, verifies restored revision with old model, then opens gate', () => {
    const sb = setupSandbox();
    try {
        const res = sb.runRelease({ SIMULATE_FAULT: 'true', MOCK_VERIFY_NEW_503: '1' });
        assert.equal(res.status, 0, res.stderr + res.stdout);
        const events = sb.readEvents();
        const verifies = events.filter((e) => e.startsWith('verify:'));
        assert.equal(verifies.length, 3, `expected 3 verifies (old, bad, restored), got: ${JSON.stringify(verifies)}`);
        assert.match(verifies[2], new RegExp(sb.oldModel), 'restored verification must check OLD model version');
        const lastVerifyIdx = events.lastIndexOf(verifies[2]);
        const openIdx = events.lastIndexOf('gate:open:run-test-01');
        assert.ok(openIdx > lastVerifyIdx, 'must reopen gate only after restored revision is verified');
    } finally {
        sb.cleanup();
    }
});

test('HTTP 503 from non-Reports endpoint fails simulate_fault even after rollback', () => {
    const sb = setupSandbox();
    try {
        const res = sb.runRelease({ SIMULATE_FAULT: 'true', MOCK_WRONG_ENDPOINT_503: '1' });
        assert.notEqual(res.status, 0, '503 from /health must not pass Reports API fault exercise');
    } finally {
        sb.cleanup();
    }
});

test('concurrent commit blocks automatic revert and leaves gate closed for operator', () => {
    const sb = setupSandbox();
    try {
        const res = sb.runRelease({ MOCK_CONCURRENT_COMMIT: '1' });
        assert.notEqual(res.status, 0);
        const events = sb.readEvents();
        assert.ok(events.includes('gate:close:run-test-01'), 'must have reached gate close before detecting drift');
        assert.ok(events.some((e) => e.startsWith('verify:')), 'must have attempted verification');
        assert.ok(!events.includes('gate:open:run-test-01'), 'must keep gate closed when HEAD drifted');
    } finally {
        sb.cleanup();
    }
});

test('failed restored verification after rollback keeps gate closed and exits non-zero', () => {
    const sb = setupSandbox();
    try {
        const res = sb.runRelease({
            SIMULATE_FAULT: 'true',
            MOCK_VERIFY_NEW_503: '1',
            MOCK_VERIFY_RESTORED_FAIL: '1',
        });
        assert.notEqual(res.status, 0);
        const events = sb.readEvents();
        assert.ok(events.includes('gate:close:run-test-01'));
        assert.ok(!events.includes('gate:open:run-test-01'), 'must keep gate closed if restored verify fails');
    } finally {
        sb.cleanup();
    }
});
