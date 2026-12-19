import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const cli = fileURLToPath(new URL('../scripts/set-release.mjs', import.meta.url));
const services = ['frontend', 'backend', 'model'];
const byService = (fn) => Object.fromEntries(services.map((name, i) => [name, fn(name, i)]));
const imageIds = byService((_, i) => 'sha256:' + String(i + 1).repeat(64));
const imageDigests = byService((_, i) => 'sha256:' + String(i + 4).repeat(64));
const refs = (kind) => byService(name => `eightd-${name}:${kind}-${imageIds[name].slice(7, 19)}`);
const registry = byService(name => `ghcr.io/team/project/eightd-${name}@${imageDigests[name]}`);
const metrics = {
    passed: true, threshold: 0.7, f1_macro: 1,
    model_version: 'a'.repeat(16), model_sha256: 'a'.repeat(64),
    dataset_sha256: 'b'.repeat(64), training_code_sha256: 'c'.repeat(64),
};
const appSha = 'd'.repeat(40);
const initial = { namespace: 'eightd-demo', patches: [{ path: 'other.json' }] };

async function fixture(t) {
    const dir = await mkdtemp(join(tmpdir(), 'nt548-release-'));
    t.after(() => rm(dir, { recursive: true, force: true }));
    const config = join(dir, 'kustomization.yaml');
    const metadata = join(dir, 'release.json');
    const env = { ...process.env, EIGHTD_RELEASE_ARTIFACT_DIR: dir, GITHUB_SHA: appSha };
    const save = (name, value) => writeFile(join(dir, name), JSON.stringify(value));
    const digests = (lines) => writeFile(join(dir, 'nt548-registry-digests.txt'), lines.join('\r\n') + '\r\n');
    await save('kustomization.yaml', initial);
    await save('model-metrics.json', metrics);
    await save('image-ids.json', imageIds);
    function run(images, ...args) {
        const result = spawnSync(process.execPath, [cli, config, ...Object.values(images), ...args],
            { encoding: 'utf8', env, timeout: 10000 });
        assert.ifError(result.error);
        return result;
    }
    return { config, metadata, env, save, digests, run };
}

const json = async path => JSON.parse(await readFile(path, 'utf8'));

test('Academy keeps imported tags, registry digests and model hash distinct across fault toggles', async t => {
    const f = await fixture(t);
    await f.digests(Object.values(registry).reverse());
    const images = refs('verified');
    for (const args of [['fault'], ['fault'], []]) {
        const result = f.run(images, ...args);
        assert.equal(result.status, 0, result.stderr);
        assert.deepEqual(await json(f.metadata), {
            appSha, images, imageIds, imageDigests,
            modelSha256: metrics.model_sha256, modelVersion: metrics.model_version,
        });
        const config = await json(f.config);
        assert.deepEqual(config.images, services.map(name => ({
            name: 'eightd-' + name, newName: 'eightd-' + name, newTag: images[name].split(':')[1],
        })));
        assert.deepEqual(config.patches.map(p => p.path), args.length ? ['other.json', 'fault-patch.json'] : ['other.json']);
    }
});

test('k3d uses local tags and does not invent registry digests', async t => {
    const f = await fixture(t);
    const images = refs('local');
    const result = f.run(images);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(await json(f.metadata), {
        appSha, images, imageIds, imageDigests: {},
        modelSha256: metrics.model_sha256, modelVersion: metrics.model_version,
    });
});

test('legacy invocation still renders pinned images without an artifact directory', async t => {
    const f = await fixture(t);
    delete f.env.EIGHTD_RELEASE_ARTIFACT_DIR;
    const result = f.run(registry);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual((await json(f.config)).images, services.map(name => ({
        name: 'eightd-' + name, newName: registry[name].split('@')[0], digest: imageDigests[name],
    })));
    await assert.rejects(readFile(f.metadata), { code: 'ENOENT' });
});

test('invalid artifacts cannot change the last release or kustomization', async t => {
    const f = await fixture(t);
    const images = refs('verified');
    const lines = Object.values(registry);
    await f.digests(lines);
    const first = f.run(images);
    assert.equal(first.status, 0, first.stderr);
    const before = await readFile(f.config, 'utf8');
    const release = await readFile(f.metadata, 'utf8');
    async function reject(reason, candidate = images) {
        const result = f.run(candidate, 'fault');
        assert.equal(result.status, 1, reason);
        assert.equal(await readFile(f.config, 'utf8'), before);
        assert.equal(await readFile(f.metadata, 'utf8'), release);
    }
    for (const update of [
        { passed: false }, { threshold: 0.6 }, { f1_macro: 0.69 },
        { threshold: 0.9, f1_macro: 0.8 }, { f1_macro: '1' },
        { model_version: 'b'.repeat(16) }, { model_sha256: 'a'.repeat(63) },
    ]) {
        await f.save('model-metrics.json', { ...metrics, ...update });
        await reject(JSON.stringify(update));
    }
    await f.save('model-metrics.json', metrics);
    f.env.GITHUB_SHA = 'short';
    await reject('invalid revision');
    f.env.GITHUB_SHA = appSha;
    await f.save('image-ids.json', { ...imageIds, backend: 'sha256:short' });
    await reject('invalid image ID');
    await f.save('image-ids.json', { ...imageIds, frontend: imageIds.model });
    await reject('different image under same tag');
    await f.save('image-ids.json', imageIds);
    await reject('wrong service', { ...images, model: images.backend });
    await reject('unbound tag', { ...images, model: 'eightd-model:latest' });
    for (const invalid of [lines.slice(1), [...lines, lines[0]], [lines[0], lines[0], lines[2]],
        [lines[0], lines[1], lines[2].slice(0, -1)]]) {
        await f.digests(invalid);
        await reject('bad registry digests');
    }
    await rm(join(f.env.EIGHTD_RELEASE_ARTIFACT_DIR, 'nt548-registry-digests.txt'));
    await reject('missing Academy digests');
    delete f.env.EIGHTD_RELEASE_ARTIFACT_DIR;
    await reject('cannot silently leave stale metadata');
});
