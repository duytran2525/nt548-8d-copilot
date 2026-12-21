import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

const workflow = name => readFileSync(new URL(`../../.github/workflows/${name}.yml`, import.meta.url), 'utf8')
    .replaceAll('\r\n', '\n');
const deploy = workflow('nt548-academy').split('\n  deploy:\n')[1];

test('only the project deploy job selects TV2, before checkout or artifact access', () => {
    assert.match(deploy, /^    runs-on: \[self-hosted, linux, x64, nt548-8d-tv2\]$/m);
    assert.match(deploy, /    steps:\n      - name: Verify TV2 Academy host before checkout\n        shell: bash\n        run: \|/);
    assert.doesNotMatch(deploy, /nt548-academy\]/);
    assert.match(workflow('nt548-lab-academy'), /runs-on: \[self-hosted, linux, nt548-academy\]/);
    assert.match(workflow('nt548-lab-terraform'), /'academy-test' && 'nt548-academy' \|\| 'nt548-labs'/);
});

test('exercise the workflow preflight against a disposable host fixture', t => {
    const dir = mkdtempSync(join(tmpdir(), 'tv2-preflight-'));
    t.after(() => rmSync(dir, { recursive: true, force: true }));
    const bash = process.platform === 'win32' ? 'D:\\Git\\bin\\bash.exe' : 'bash';
    const script = deploy.split('        run: |\n')[1].split('\n      - uses: actions/checkout@v4')[0]
        .replaceAll('/etc/eightd-academy-tv2.sha256', 'host.sha256')
        .replaceAll('/sys/class/dmi/id/board_asset_tag', 'machine')
        .replaceAll('/usr/local/lib/eightd/academy-node', './helper.exe');
    writeFileSync(join(dir, 'helper.exe'), '');
    chmodSync(join(dir, 'helper.exe'), 0o755);
    const fixture = `
        id() { echo "$ACCOUNT"; }
        stat() { echo "$PIN_MODE"; }
        git() { echo "$BRANCH"; }
        systemctl() { [[ "$3" != "$DOWN" ]]; }
        echo expected > machine
        if [[ "$MISSING" != yes ]]; then sha256sum machine > host.sha256; fi
        echo "$MACHINE" > machine
    `;
    const run = (overrides = {}) => spawnSync(bash, ['-c', fixture + script], {
        cwd: dir, encoding: 'utf8',
        env: { ...process.env, RUNNER_NAME: 'eightd-academy-tv2', RUNNER_OS: 'Linux', RUNNER_ARCH: 'X64',
            ACCOUNT: 'eightd-ci', PIN_MODE: '0:644', MACHINE: 'expected', BRANCH: 'gitops-demo',
            MISSING: 'no', DOWN: '', ...overrides },
    });
    const ok = run();
    assert.equal(ok.status, 0, ok.stderr);
    for (const [env, reason] of [
        [{ RUNNER_NAME: 'eightd-academy' }, 'runner'],
        [{ RUNNER_OS: 'Windows' }, 'runner'],
        [{ RUNNER_ARCH: 'ARM64' }, 'runner'],
        [{ ACCOUNT: 'root' }, 'account'],
        [{ PIN_MODE: '1000:644' }, 'pin'],
        [{ PIN_MODE: '0:666' }, 'pin'],
        [{ MACHINE: 'other' }, 'instance'],
        [{ DOWN: 'k3s' }, 'k3s'],
        [{ DOWN: 'eightd-gitops' }, 'git'],
        [{ BRANCH: 'main' }, 'branch'],
        [{ MISSING: 'yes' }, 'pin'],
    ]) {
        if (env.MISSING) rmSync(join(dir, 'host.sha256'));
        const rejected = run(env);
        assert.equal(rejected.status, 1, JSON.stringify(env));
        assert.ok(rejected.stderr.includes(`failed (${reason})`), rejected.stderr);
    }
});
