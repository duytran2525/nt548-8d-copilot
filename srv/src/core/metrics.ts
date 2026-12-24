import { Counter, Histogram, Registry } from 'prom-client';

export type MetricRoute = 'reports' | 'suggest' | 'other';
export type StatusClass = '2xx' | '4xx' | '5xx' | 'other';
export type AnalysisResult = 'analyzed' | 'failed';

const registry = new Registry();

const httpRequestsTotal = new Counter({
    name: 'eightd_http_requests_total',
    help: 'Total HTTP requests handled by the 8D Copilot backend.',
    labelNames: ['route', 'status_class'] as const,
    registers: [registry],
});

const httpDurationSeconds = new Histogram({
    name: 'eightd_http_duration_seconds',
    help: 'HTTP request duration in seconds by route and status class.',
    labelNames: ['route', 'status_class'] as const,
    buckets: [0.1, 0.25, 0.5, 1, 2.5, 5],
    registers: [registry],
});

const analysisTotal = new Counter({
    name: 'eightd_analysis_total',
    help: 'Total completed 8D analysis runs by final outcome.',
    labelNames: ['result'] as const,
    registers: [registry],
});

const analysisDurationSeconds = new Histogram({
    name: 'eightd_analysis_duration_seconds',
    help: 'End-to-end 8D analysis duration in seconds until final database write.',
    labelNames: ['result'] as const,
    buckets: [1, 5, 15, 30, 60, 120, 180],
    registers: [registry],
});

export function classifyRoute(rawPath: string): MetricRoute {
    const path = (rawPath || '').split('?', 1)[0];
    if (/^\/(?:api\/cnma\/EIGHTD_SRV|odata\/[^/]+)\/Reports(?:\/|\(|$)/.test(path)) {
        return 'reports';
    }
    if (/^\/(?:api\/cnma\/EIGHTD_SRV|odata\/[^/]+)\/suggestDefectGroup(?:\/|\(|$)/.test(path)) {
        return 'suggest';
    }
    return 'other';
}

function classifyStatus(statusCode: number): StatusClass {
    if (statusCode >= 200 && statusCode < 300) return '2xx';
    if (statusCode >= 400 && statusCode < 500) return '4xx';
    if (statusCode >= 500 && statusCode < 600) return '5xx';
    return 'other';
}

export function recordRequest(route: MetricRoute, statusCode: number, seconds: number): void {
    const statusClass = classifyStatus(statusCode);
    const safeSeconds = Number.isFinite(seconds) && seconds >= 0 ? seconds : 0;
    httpRequestsTotal.inc({ route, status_class: statusClass });
    httpDurationSeconds.observe({ route, status_class: statusClass }, safeSeconds);
}

export function recordAnalysis(result: AnalysisResult, seconds: number): void {
    const safeSeconds = Number.isFinite(seconds) && seconds >= 0 ? seconds : 0;
    analysisTotal.inc({ result });
    analysisDurationSeconds.observe({ result }, safeSeconds);
}

export async function renderMetrics(): Promise<string> {
    return registry.metrics();
}

export function metricsContentType(): string {
    return registry.contentType;
}

export function resetMetricsForTest(): void {
    registry.resetMetrics();
}
