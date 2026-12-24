import {
    classifyRoute,
    metricsContentType,
    recordAnalysis,
    recordRequest,
    renderMetrics,
    resetMetricsForTest,
} from '../metrics';

describe('NT548 O1 Prometheus metrics', () => {
    beforeEach(() => {
        resetMetricsForTest();
    });

    it('maps distinct report UUID paths to a single reports route label', () => {
        expect(classifyRoute('/api/cnma/EIGHTD_SRV/Reports(11111111-2222-3333-4444-555555555555)')).toBe('reports');
        expect(classifyRoute('/api/cnma/EIGHTD_SRV/Reports(aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee)?$select=ID,status')).toBe('reports');
        expect(classifyRoute('/api/cnma/EIGHTD_SRV/Reports')).toBe('reports');
        expect(classifyRoute('/api/cnma/EIGHTD_SRV/suggestDefectGroup')).toBe('suggest');
        expect(classifyRoute('/health')).toBe('other');
    });

    it('aggregates different report IDs under one label and counts errors once', async () => {
        recordRequest(classifyRoute('/api/cnma/EIGHTD_SRV/Reports(11111111-2222-3333-4444-555555555555)'), 200, 0.05);
        recordRequest(classifyRoute('/api/cnma/EIGHTD_SRV/Reports(aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee)'), 200, 0.15);
        recordRequest(classifyRoute('/api/cnma/EIGHTD_SRV/Reports(aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee)'), 503, 0.02);
        recordRequest(classifyRoute('/api/cnma/EIGHTD_SRV/suggestDefectGroup'), 200, 0.12);

        const body = await renderMetrics();
        expect(metricsContentType()).toContain('text/plain');
        expect(body).toContain('eightd_http_requests_total{route="reports",status_class="2xx"} 2');
        expect(body).toContain('eightd_http_requests_total{route="reports",status_class="5xx"} 1');
        expect(body).toContain('eightd_http_requests_total{route="suggest",status_class="2xx"} 1');
        expect(body).not.toContain('11111111-2222-3333-4444-555555555555');
        expect(body).not.toContain('aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee');
        expect(body).toContain('eightd_http_duration_seconds_bucket{le="0.1",route="reports",status_class="2xx"} 1');
        expect(body).toContain('eightd_http_duration_seconds_bucket{le="0.25",route="reports",status_class="2xx"} 2');
    });

    it('records both analyzed and failed 8D analysis outcomes and durations', async () => {
        recordAnalysis('analyzed', 4.2);
        recordAnalysis('failed', 1.8);

        const body = await renderMetrics();
        expect(body).toContain('eightd_analysis_total{result="analyzed"} 1');
        expect(body).toContain('eightd_analysis_total{result="failed"} 1');
        expect(body).toContain('eightd_analysis_duration_seconds_bucket{le="5",result="analyzed"} 1');
        expect(body).toContain('eightd_analysis_duration_seconds_bucket{le="5",result="failed"} 1');
    });
});
