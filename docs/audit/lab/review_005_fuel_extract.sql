-- Parâmetros psql start_minute e end_at em UTC. Para ampliar o recorte, usar uma réplica.
-- Exigir uma única abertura de viagem no minuto e retornar apenas agregados.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '1200ms';
WITH candidates AS MATERIALIZED (
    SELECT id, started_at FROM public.trips
    WHERE started_at >= :'start_minute'::timestamptz
      AND started_at < :'start_minute'::timestamptz + interval '1 minute'
), trip AS (
    SELECT * FROM candidates WHERE (SELECT count(*) FROM candidates) = 1
), bounded AS MATERIALIZED (
    SELECT sample.* FROM trip CROSS JOIN LATERAL (
        SELECT raw->>'core_uid' AS producer, raw->>'boot_id' AS boot,
               raw->'time_valid' AS valid, raw->'w183' AS windows
        FROM public.telemetry_samples
        WHERE trip_id = trip.id AND ts BETWEEN trip.started_at AND :'end_at'::timestamptz
        ORDER BY ts LIMIT 6501
    ) sample
), fields AS (
    SELECT producer, boot, w->>0 AS slot, w->>1 AS end_ms, w->>2 AS ul, w->>3 AS covered
    FROM bounded CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(windows)='array' THEN windows ELSE '[]'::jsonb END
    ) w
    WHERE valid='true'::jsonb AND producer IS NOT NULL AND boot IS NOT NULL
      AND CASE WHEN jsonb_typeof(w)='array' THEN jsonb_array_length(w) IN (8,14) ELSE false END
      AND (w->>0) ~ '^[0-9]{1,10}$' AND (w->>1) ~ '^[0-9]{13}$'
      AND (w->>2) ~ '^[0-9]{1,10}$' AND (w->>3) ~ '^[0-9]{1,5}$'
), distinct_windows AS MATERIALIZED (
    SELECT producer, boot, slot, min(ul::numeric) AS ul, min(covered::numeric) AS covered,
           count(DISTINCT (ul,covered,end_ms)) AS variants
    FROM fields, trip
    WHERE covered::numeric BETWEEN 0 AND 10000
      AND to_timestamp(end_ms::double precision / 1000) BETWEEN trip.started_at AND :'end_at'::timestamptz
    GROUP BY producer, boot, slot
)
SELECT (SELECT count(*) FROM candidates) AS matched_trips,
       (SELECT count(*) FROM bounded) AS envelopes,
       (SELECT count(*) FROM bounded WHERE jsonb_typeof(windows)='array') AS envelopes_w183,
       (SELECT count(*) FROM fields) AS candidate_windows, count(*) FILTER (WHERE variants=1) AS distinct_windows,
       count(*) FILTER (WHERE variants>1) AS conflicting_slots,
       sum(covered) FILTER (WHERE variants=1) / 1000 AS covered_s,
       sum(ul) FILTER (WHERE variants=1) / 1000000 AS observed_183_l
FROM distinct_windows;
COMMIT;
