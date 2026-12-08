-- Contagens de pedidos registrados pelos produtos. A unidade faturada depende do contrato HERE.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '1200ms';
SELECT 'TruckBox' AS product, count(*) AS attempts,
       count(DISTINCT (requested_at AT TIME ZONE 'UTC')::date) AS active_dates,
       count(*) FILTER (WHERE elevation_requested) AS with_elevation,
       count(*) FILTER (WHERE http_status BETWEEN 200 AND 299) AS status_2xx
FROM truckbox_trip_v1.here_requests
WHERE requested_at >= '2026-11-08 00:00Z' AND requested_at < '2026-12-08 00:00Z'
UNION ALL
SELECT 'Carga Alerta', count(*), count(DISTINCT (attempted_at AT TIME ZONE 'UTC')::date), NULL, NULL
FROM public.ca_here_attempts
WHERE attempted_at >= '2026-11-08 00:00Z' AND attempted_at < '2026-12-08 00:00Z';
COMMIT;
