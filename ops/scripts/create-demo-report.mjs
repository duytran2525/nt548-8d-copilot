import { readFile } from 'node:fs/promises';

const url = new URL('/api/cnma/EIGHTD_SRV/analyzeFromJson',
    process.env.EIGHTD_SMOKE_URL ?? 'http://127.0.0.1:8088');
const payload = JSON.parse(await readFile(new URL('../../test-case-valid-sample.json', import.meta.url), 'utf8'));
delete payload.notificationId;

const result = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ payload: JSON.stringify(payload), title: 'NT548 persistence verification' }),
    signal: AbortSignal.timeout(30000),
});
const response = await result.json();
if (!result.ok || !/^[0-9a-f-]{36}$/i.test(response.value ?? '')) {
    throw new Error('Could not create the demo report (HTTP ' + result.status + '): '
        + (response.error?.message ?? 'unexpected response'));
}
console.log(response.value);
