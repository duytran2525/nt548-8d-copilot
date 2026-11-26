import { readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';

const [mode, repository, revision = 'gitops-demo'] = process.argv.slice(2);
const namespace = 'eightd-demo';

function apply(resource) {
    const applied = spawnSync('kubectl', ['apply', '-f', '-'], {
        input: JSON.stringify(resource), encoding: 'utf8',
    });
    if (applied.status !== 0) {
        const name = resource.kind + '/' + resource.metadata.name;
        if (applied.error) throw applied.error;
        // Kubernetes errors may contain the manifest and its Secret values.
        throw new Error('kubectl could not apply ' + name + ' (exit ' + applied.status + ')');
    }
    console.log(applied.stdout.trim());
}

if (mode === 'credentials') {
    const path = new URL('../../.env.nt548.local', import.meta.url);
    const values = Object.fromEntries((await readFile(path, 'utf8')).trim().split(/\r?\n/).map((line) => {
        const separator = line.indexOf('=');
        return [line.slice(0, separator), line.slice(separator + 1).replace(/^"|"$/g, '')];
    }));
    const stringData = Object.fromEntries(['POSTGRES_PASSWORD', 'EIGHTD_DEMO_PASSWORD', 'EIGHTD_DEMO_AUTH_HEADER'].map((key) => {
        if (!values[key]) throw new Error('Missing demo credential: ' + key);
        return [key, values[key]];
    }));
    apply({ apiVersion: 'v1', kind: 'Namespace', metadata: { name: namespace } });
    apply({
        apiVersion: 'v1', kind: 'Secret', metadata: { name: 'eightd-credentials', namespace },
        type: 'Opaque', stringData,
    });
} else if (mode === 'application' && repository) {
    apply({
        apiVersion: 'argoproj.io/v1alpha1',
        kind: 'Application',
        metadata: { name: 'eightd', namespace: 'argocd' },
        spec: {
            project: 'default',
            source: { repoURL: repository, targetRevision: revision, path: 'ops/k8s' },
            destination: { server: 'https://kubernetes.default.svc', namespace },
            syncPolicy: { automated: { prune: true, selfHeal: true } },
        },
    });
} else {
    throw new Error('Usage: node kube-demo.mjs credentials | application REPO_URL [REVISION]');
}
