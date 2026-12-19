import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';

const appRoot = fileURLToPath(new URL('../../', import.meta.url));
const require = createRequire(import.meta.url);

function requireVariable(name) {
    const value = process.env[name];
    if (!value) throw new Error('Missing environment variable ' + name);
    return value;
}

const mode = process.argv[2];
if (mode !== 'serve' && mode !== 'migrate') throw new Error('Expected serve or migrate');

const credentials = {
    host: requireVariable('POSTGRES_HOST'),
    port: Number(process.env.POSTGRES_PORT ?? 5432),
    database: requireVariable('POSTGRES_DB'),
    user: requireVariable('POSTGRES_USER'),
    password: requireVariable('POSTGRES_PASSWORD'),
    ssl: false,
};
const users = {
    admin: {
        password: requireVariable('EIGHTD_DEMO_PASSWORD'),
        roles: ['admin', 'Admin', 'authenticated-user'],
    },
    developer: false,
    '*': false,
};
process.env.CDS_CONFIG = JSON.stringify({
    requires: {
        db: { kind: 'postgres', credentials, schema_evolution: 'auto' },
        auth: { kind: 'mocked', users },
    },
});

if (mode === 'serve') {
    const server = spawn(process.execPath, [
        resolve(appRoot, 'node_modules/@sap/cds/bin/serve.js'), '--port', '4008',
    ], { cwd: resolve(appRoot, 'gen/srv'), stdio: 'inherit' });
    for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => server.kill(signal));
    server.on('error', (error) => {
        console.error('Backend could not start:', error.message);
        process.exitCode = 1;
    });
    server.on('exit', (code) => { process.exitCode = code ?? 1; });
} else {
    process.chdir(appRoot);
    const cds = require('@sap/cds');
    const { Client } = require('pg');
    const guard = new Client(credentials);
    await guard.connect();
    try {
        await guard.query('SELECT pg_advisory_lock($1)', [54808]);
        await guard.query('CREATE EXTENSION IF NOT EXISTS vector');
        await guard.query('CREATE EXTENSION IF NOT EXISTS "uuid-ossp"');
        await guard.query('CREATE EXTENSION IF NOT EXISTS pg_trgm');
        if (process.env.NT548_RELEASE_GATE === 'true') {
            await guard.query(`
                CREATE TABLE IF NOT EXISTS nt548_release_gate (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    closed BOOLEAN NOT NULL DEFAULT FALSE,
                    owner_run VARCHAR(64),
                    closed_at TIMESTAMPTZ
                )
            `);
            await guard.query(`
                INSERT INTO nt548_release_gate (id, closed, owner_run, closed_at)
                VALUES (1, FALSE, NULL, NULL)
                ON CONFLICT (id) DO NOTHING
            `);
        }
        const db = await cds.connect.to('db');
        try {
            const model = await cds.load(['db', 'srv']);
            await cds.deploy(model, { schema_evolution: 'auto' }).to(db);
        } finally {
            await db.disconnect();
        }
    } catch (error) {
        console.error('Database initialization failed:', error.message);
        process.exitCode = 1;
    } finally {
        await guard.end();
    }
}
