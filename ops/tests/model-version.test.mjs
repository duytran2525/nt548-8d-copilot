import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const smoke = fileURLToPath(new URL('../scripts/smoke.mjs', import.meta.url));
const fixture = new URL('./fixtures/model-smoke-fetch.mjs', import.meta.url).href;
const reportId = '0c98b870-6519-4907-9440-e56aa6efbdda';
// Run 46622539923 recorded different versions in the training and Compose jobs.
const expected = '7fa79ce491a8da1b';
const actual = '7a2e069ac51d9c5b';

function run(overrides = {}) {
    const env = { ...process.env };
    for (const name of Object.keys(env)) {
        if (/^(EIGHTD_|TEST_)/.test(name)) delete env[name];
    }
    const child = spawnSync(process.execPath, ['--import', fixture, smoke], {
        encoding: 'utf8', timeout: 10000,
        env: {
            ...env, EIGHTD_SMOKE_STRICT: 'true', EIGHTD_SMOKE_REPORT_ID: reportId,
            EIGHTD_EXPECTED_MODEL_VERSION: expected, TEST_ACTUAL_MODEL_VERSION: expected,
            ...overrides,
        },
    });
    assert.ifError(child.error);
    return child;
}

test('strict smoke rejects a different but well-formed model version', () => {
    assert.notEqual(expected, actual);
    const result = run({ TEST_ACTUAL_MODEL_VERSION: actual });
    assert.equal(result.status, 1, result.stdout);
    assert.match(JSON.parse(result.stderr).reason, /model version/i);
});

test('strict smoke checks the approved model during capture and after rollback', () => {
    const capture = run();
    assert.equal(capture.status, 0, capture.stderr);
    const result = JSON.parse(capture.stdout);
    assert.equal(result.status, 'passed');
    assert.equal(result.reportId, reportId);
    assert.equal(result.reportStatus, 'Analyzed');
    assert.deepEqual(result.codes, ['D1', 'D2', 'D3', 'D4', 'D5', 'D6', 'D7', 'D8']);
    assert.match(result.reportSha256, /^[a-f0-9]{64}$/);
    assert.equal(result.modelVersion, expected);
    const compare = { EIGHTD_EXPECTED_REPORT_SHA256: result.reportSha256 };
    const tampered = run({ EIGHTD_EXPECTED_REPORT_SHA256: '0'.repeat(64) });
    assert.equal(tampered.status, 1, tampered.stdout);
    const stale = run({ ...compare, TEST_ACTUAL_MODEL_VERSION: actual });
    assert.equal(stale.status, 1, stale.stdout);
    const restored = run(compare);
    assert.equal(restored.status, 0, restored.stderr);
    assert.equal(JSON.parse(restored.stdout).modelVersion, expected);
});

test('strict smoke requires a model version even if the optional check is disabled', () => {
    const missing = run({ EIGHTD_EXPECTED_MODEL_VERSION: undefined, EIGHTD_SMOKE_MODEL: 'false' });
    assert.equal(missing.status, 1, missing.stdout);
    const malformed = run({ EIGHTD_EXPECTED_MODEL_VERSION: 'BAD', TEST_ACTUAL_MODEL_VERSION: 'BAD' });
    assert.equal(malformed.status, 1, malformed.stdout);
    const bypass = run({ TEST_ACTUAL_MODEL_VERSION: actual, EIGHTD_SMOKE_MODEL: 'false' });
    assert.equal(bypass.status, 1, bypass.stdout);
});

for (const group of ['assembly', 'dimensional', 'surface']) {
    test('strict smoke checks the predicted group and version for ' + group, () => {
        const wrong = run({ TEST_WRONG_GROUP: group });
        assert.equal(wrong.status, 1, wrong.stdout);
        const mismatch = run({ TEST_MISMATCH_GROUP: group });
        assert.equal(mismatch.status, 1, mismatch.stdout);
    });
}
