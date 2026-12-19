import { existsSync } from 'node:fs';
import { readFile, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

const [path, frontend, backend, model, mode] = process.argv.slice(2);
if (!path || !frontend || !backend || !model || (mode && mode !== 'fault')) {
    throw new Error('Usage: node set-release.mjs KUSTOMIZATION FRONTEND BACKEND MODEL [fault]');
}
const configuration = JSON.parse(await readFile(path, 'utf8'));
const imageRefs = { frontend, backend, model };
const services = Object.keys(imageRefs);
const releasePath = join(dirname(path), 'release.json');
const artifactDir = process.env.EIGHTD_RELEASE_ARTIFACT_DIR;

async function registryDigests(local) {
    const file = join(artifactDir, 'nt548-registry-digests.txt');
    if (local && !existsSync(file)) return {};
    const digests = {};
    const lines = (await readFile(file, 'utf8')).trim().split(/\r?\n/);
    let repository;
    for (const line of lines) {
        const match = line.match(/^(ghcr\.io\/[a-z0-9._-]+\/[a-z0-9._-]+)\/eightd-(frontend|backend|model)@(sha256:[a-f0-9]{64})$/);
        if (!match) throw new Error('Invalid registry digest reference');
        const [, prefix, service, digest] = match;
        repository ??= prefix;
        if (repository !== prefix || digests[service]) throw new Error('Inconsistent registry digest list');
        digests[service] = digest;
    }
    if (lines.length !== services.length) throw new Error('Missing registry digest');
    return digests;
}

async function releaseMetadata() {
    const appSha = process.env.GITHUB_SHA;
    if (!/^[a-f0-9]{40}$/.test(appSha)) throw new Error('Invalid GITHUB_SHA');
    const metrics = JSON.parse(await readFile(join(artifactDir, 'model-metrics.json'), 'utf8'));
    const { model_version: modelVersion, model_sha256: modelSha256, passed, threshold, f1_macro: f1 } = metrics;
    if (passed !== true || !Number.isFinite(threshold) || !Number.isFinite(f1)
        || threshold < 0.7 || threshold > f1 || f1 > 1
        || typeof modelSha256 !== 'string' || !/^[a-f0-9]{64}$/.test(modelSha256)
        || modelVersion !== modelSha256.slice(0, 16)) {
        throw new Error('Invalid release model metrics');
    }

    const ids = JSON.parse(await readFile(join(artifactDir, 'image-ids.json'), 'utf8'));
    const imageIds = {};
    const local = frontend.startsWith('eightd-frontend:local-');
    const imageDigests = await registryDigests(local);
    for (const service of services) {
        const id = ids[service];
        if (typeof id !== 'string' || !/^sha256:[a-f0-9]{64}$/.test(id)) {
            throw new Error('Invalid image ID for ' + service);
        }
        const tag = `eightd-${service}:${local ? 'local' : 'verified'}-${id.slice(7, 19)}`;
        if (imageRefs[service] !== tag) throw new Error('Image reference does not match ID for ' + service);
        imageIds[service] = id;
    }
    return { appSha, images: imageRefs, imageIds, imageDigests, modelVersion, modelSha256 };
}

configuration.images = Object.entries(imageRefs).map(([service, reference]) => {
    const match = reference.match(/^([a-z0-9][a-z0-9./-]*)(?:@sha256:([a-f0-9]{64})|:([a-zA-Z0-9_.-]+))$/);
    if (!match) throw new Error('Invalid image reference for ' + service);
    const [, newName, digest, tag] = match;
    return { name: 'eightd-' + service, newName, ...(digest ? { digest: 'sha256:' + digest } : { newTag: tag }) };
});

const patch = 'fault-patch.json';
const previousPatches = (configuration.patches ?? []).filter((entry) => entry.path !== patch);
if (mode === 'fault') previousPatches.push({
    path: patch,
    target: { kind: 'Deployment', name: 'backend' },
});
if (previousPatches.length) configuration.patches = previousPatches;
else delete configuration.patches;

// The legacy OIDC workflow passes registry refs without an artifact bundle.
if (artifactDir !== undefined) {
    if (!artifactDir) throw new Error('Empty EIGHTD_RELEASE_ARTIFACT_DIR');
    const release = await releaseMetadata();
    await writeFile(releasePath, JSON.stringify(release, null, 2) + '\n');
} else if (existsSync(releasePath)) {
    throw new Error('Updating this release requires EIGHTD_RELEASE_ARTIFACT_DIR');
}
await writeFile(path, JSON.stringify(configuration, null, 2) + '\n');
