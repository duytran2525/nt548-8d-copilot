-- Deterministic single-line JSON fingerprint for NT548 B1/B2 verification.
-- Table/column names verified against real PostgreSQL 16 (pgvector:0.8.2-pg16):
--   cnma_proresolve_reports (id, status, ...)
--   cnma_proresolve_disciplines (report_id, code, sequence, ...)
--   cnma_proresolve_reviewevents (reportid, disciplinecode, ...)
SELECT json_build_object(
    'reports', (SELECT count(*) FROM cnma_proresolve_reports),
    'disciplines', (SELECT count(*) FROM cnma_proresolve_disciplines),
    'reviewEvents', (SELECT count(*) FROM cnma_proresolve_reviewevents),
    'analyzedWithInvalidDisciplines', (
        SELECT count(*) FROM cnma_proresolve_reports r
        WHERE r.status = 'Analyzed'
          AND (
              (SELECT count(*) FROM cnma_proresolve_disciplines d WHERE d.report_id = r.id) <> 8
              OR (SELECT count(DISTINCT d.code) FROM cnma_proresolve_disciplines d WHERE d.report_id = r.id AND d.code IN ('D1','D2','D3','D4','D5','D6','D7','D8')) <> 8
          )
    ),
    'reportsSha256', encode(sha256(convert_to(COALESCE((
        SELECT string_agg(
            concat_ws('|', r.id, COALESCE(r.status, ''), COALESCE(r.notificationid, ''), COALESCE(r.symptomshorttext, '')),
            E'\n' ORDER BY r.id
        )
        FROM cnma_proresolve_reports r
    ), ''), 'UTF8')), 'hex'),
    'disciplinesSha256', encode(sha256(convert_to(COALESCE((
        SELECT string_agg(
            concat_ws('|', d.report_id, COALESCE(d.code, ''), COALESCE(d.sequence::text, ''), COALESCE(d.title, ''), COALESCE(d.summary, ''), COALESCE(d.content, ''), COALESCE(d.reviewstatus, '')),
            E'\n' ORDER BY d.report_id, d.code, d.sequence, d.id
        )
        FROM cnma_proresolve_disciplines d
    ), ''), 'UTF8')), 'hex'),
    'reviewEventsSha256', encode(sha256(convert_to(COALESCE((
        SELECT string_agg(
            concat_ws('|', e.id, COALESCE(e.reportid, ''), COALESCE(e.disciplinecode, ''), COALESCE(e.fromstatus, ''), COALESCE(e.tostatus, ''), COALESCE(e.actor, ''), COALESCE(e.eventtype, ''), COALESCE(to_char(e.at, 'YYYY-MM-DD"T"HH24:MI:SS.US'), '')),
            E'\n' ORDER BY e.reportid, e.at, e.id
        )
        FROM cnma_proresolve_reviewevents e
    ), ''), 'UTF8')), 'hex')
)::text;
