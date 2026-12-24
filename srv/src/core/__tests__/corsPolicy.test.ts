import { isAllowedOrigin } from '../corsPolicy';

const previous = process.env.CORS_ORIGINS;
afterEach(() => {
    if (previous === undefined) delete process.env.CORS_ORIGINS;
    else process.env.CORS_ORIGINS = previous;
});

test('accepts requests without an Origin and local development pages', () => {
    delete process.env.CORS_ORIGINS;
    for (const origin of [undefined, 'http://localhost:5173', 'http://127.0.0.1:8088', 'http://[::1]:4008'])
        expect(isAllowedOrigin(origin)).toBe(true);
});

test('rejects foreign, lookalike and malformed origins', () => {
    delete process.env.CORS_ORIGINS;
    for (const origin of ['https://example.org', 'http://localhost.example.org', 'http://127.0.0.1.example.org', 'null', 'nonsense'])
        expect(isAllowedOrigin(origin)).toBe(false);
});

test('accepts only the exact origins listed in CORS_ORIGINS', () => {
    process.env.CORS_ORIGINS = 'https://demo.example.org, https://qa.example.org';
    expect(isAllowedOrigin('https://qa.example.org')).toBe(true);
    expect(isAllowedOrigin('https://other.example.org')).toBe(false);
});
