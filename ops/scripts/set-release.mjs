import { readFile, writeFile } from 'node:fs/promises';

const [path, frontend, backend, model, mode] = process.argv.slice(2);
if (!path || !frontend || !backend || !model || (mode && mode !== 'fault')) {
    throw new Error('Usage: node set-release.mjs KUSTOMIZATION FRONTEND BACKEND MODEL [fault]');
}
const configuration = JSON.parse(await readFile(path, 'utf8'));
const imageRefs = { frontend, backend, model };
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
await writeFile(path, JSON.stringify(configuration, null, 2) + '\n');
