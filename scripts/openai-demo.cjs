// Local-only launcher. Read the two OpenAI settings without sourcing the entire file.
const fs = require('node:fs');
const path = require('node:path');
const { parseEnv } = require('node:util');
const { execFileSync } = require('node:child_process');
const { once } = require('node:events');

const root = path.resolve(__dirname, '..');
const ui = path.join(root, 'app/8D_hackathon_ui');
const dir = path.join(root, 'ops/.local/openai-demo');
const db = path.join(dir, 'demo.sqlite');
const host = '127.0.0.1';
const port = 5558;
const url = 'http://' + host + ':' + port;

async function start() {
  const envFile = path.resolve(process.argv[2] || '.env');
  if (!fs.existsSync(envFile)) throw new Error('Pass a local .env file with OPENAI_API_KEY and OPENAI_MODEL');
  const { OPENAI_API_KEY: key, OPENAI_MODEL: model } = parseEnv(fs.readFileSync(envFile, 'utf8'));
  if (!key?.startsWith('sk-') || !/^gpt-[A-Za-z0-9.-]+$/.test(model || '')) {
    throw new Error('Invalid OPENAI_API_KEY or OPENAI_MODEL');
  }
  process.chdir(root);
  const probe = require('node:net').createServer();
  probe.listen(port, host);
  await once(probe, 'listening');
  probe.close();
  await once(probe, 'close');
  fs.mkdirSync(dir, { recursive: true });

  // The client build gets only the public model name. Never forward a credential.
  const buildEnv = Object.fromEntries(Object.entries(process.env).filter(([name]) =>
    !/^VITE_|KEY|PASSWORD|SECRET|TOKEN/i.test(name)));
  Object.assign(buildEnv, { VITE_OPENAI_DEMO_MODEL: model, VITE_BACKEND_URL: '', VITE_NT548_DEMO: 'false' });
  execFileSync(process.execPath, ['scripts/bundle-library.mjs'], { stdio: 'inherit', env: buildEnv });
  execFileSync(process.execPath, ['node_modules/vite/bin/vite.js', 'build', '--outDir',
    path.join(dir, 'ui'), '--emptyOutDir', '--logLevel', 'error'], { cwd: ui, stdio: 'inherit', env: buildEnv });

  Object.assign(process.env, {
    EIGHTD_OPENAI_DEMO: 'true', OPENAI_API_KEY: key.trim(), OPENAI_MODEL: model,
    MOCK_LLM: 'false', EMBEDDINGS_DISABLED: 'true', NODE_ENV: 'development',
  });
  require('tsx/cjs');
  const express = require('express');
  const cds = require('@sap/cds');
  require('../srv/server.ts');
  cds.requires.db = { kind: 'sqlite', impl: '@cap-js/sqlite', credentials: { url: db } };
  const app = express();
  app.use((req, res, next) => {
    if (req.get('host') !== host + ':' + port ||
        (req.get('origin') && req.get('origin') !== url) ||
        req.get('sec-fetch-site') === 'cross-site' && req.get('sec-fetch-mode') !== 'navigate') {
      return res.sendStatus(403);
    }
    res.set('X-Frame-Options', 'DENY');
    next();
  });
  const server = await cds.server({
    app, port: { port, host }, static: path.join(dir, 'ui'),
    index: false, cors: false, in_memory: !fs.existsSync(db),
  });
  if (!server.listening) await once(server, 'listening');
  cds.emit('listening', { server, url });
  if (process.platform === 'win32' && process.argv.includes('--open')) {
    require('node:child_process').execFile('explorer.exe', [url + '/#/8d'], { windowsHide: true });
  }
  console.log('[8D Copilot] OpenAI · ' + model + ' · ' + url + '/#/8d');
}

start().catch(error => {
  console.error('[8D Copilot]', error.code === 'EADDRINUSE' ? 'Port 5558 already in use.' : error.message.replace(/sk-[\w-]+/g, '[redacted]'));
  process.exit(1);
});
