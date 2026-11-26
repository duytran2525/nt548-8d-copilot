import { randomBytes } from 'node:crypto';
import { writeFile } from 'node:fs/promises';

const path = new URL('../../.env.nt548.local', import.meta.url);
const dbPassword = randomBytes(24).toString('hex');
const demoPassword = randomBytes(24).toString('hex');
const authorization = 'Basic ' + Buffer.from('admin:' + demoPassword).toString('base64');

try {
    await writeFile(path, [
        'POSTGRES_PASSWORD=' + dbPassword,
        'EIGHTD_DEMO_PASSWORD=' + demoPassword,
        'EIGHTD_DEMO_AUTH_HEADER="' + authorization + '"',
        '',
    ].join('\n'), { flag: 'wx', mode: 0o600 });
    console.log('Created .env.nt548.local with generated demo credentials.');
} catch (error) {
    if (error.code !== 'EEXIST') throw error;
    console.log('Using the existing .env.nt548.local.');
}
