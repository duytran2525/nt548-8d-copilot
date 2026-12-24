const LOCAL = new Set(['localhost', '127.0.0.1', '[::1]']);

/**
 * Nginx serves the UI and the API from one origin, so other sites get no CORS access.
 * Set CORS_ORIGINS (comma separated) when the UI runs on another origin.
 */
export function isAllowedOrigin(origin: string | undefined): boolean {
    if (!origin) return true;
    if ((process.env.CORS_ORIGINS ?? '').split(',').some(item => item.trim() === origin)) return true;
    try {
        return LOCAL.has(new URL(origin).hostname);
    } catch {
        return false;
    }
}
