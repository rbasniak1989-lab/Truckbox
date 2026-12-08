-- Coleta de catálogo, adequada a duas sessões em horários conhecidos.
-- Registrar o resultado fora do banco e comparar resets antes de dividir pelo intervalo.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '2s';

SELECT clock_timestamp() AS captured_at, d.stats_reset, d.xact_commit, d.xact_rollback,
       d.tup_inserted, d.tup_updated, d.tup_deleted, d.tup_returned, d.tup_fetched,
       d.blks_read, d.blks_hit, d.temp_bytes, d.deadlocks,
       w.wal_bytes, w.stats_reset AS wal_reset, pg_database_size(current_database()) AS db_bytes
FROM pg_stat_database d CROSS JOIN pg_stat_wal w
WHERE d.datname = current_database();

SELECT n.nspname, t.relname, pg_table_size(t.oid) AS data_bytes,
       pg_indexes_size(t.oid) AS index_bytes, pg_total_relation_size(t.oid) AS total_bytes
FROM pg_class t JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE t.relkind IN ('r','p','m') AND n.nspname !~ '^pg_(toast|temp)'
ORDER BY 1,2;

SELECT n.nspname, t.relname AS table_name, i.relname AS index_name,
       pg_relation_size(i.oid) AS bytes
FROM pg_index x JOIN pg_class i ON i.oid = x.indexrelid
JOIN pg_class t ON t.oid = x.indrelid JOIN pg_namespace n ON n.oid = i.relnamespace
WHERE n.nspname !~ '^pg_(toast|temp)' ORDER BY 1,2,3;

SELECT schemaname,relname,n_live_tup,n_dead_tup,last_autovacuum,last_autoanalyze,
       seq_scan,seq_tup_read,idx_scan,n_tup_ins,n_tup_upd,n_tup_del
FROM pg_stat_user_tables ORDER BY 1,2;

SELECT queryid,calls,total_exec_time,mean_exec_time,shared_blks_read,
       shared_blks_hit,temp_blks_read,temp_blks_written
FROM extensions.pg_stat_statements
WHERE dbid=(SELECT oid FROM pg_database WHERE datname=current_database())
ORDER BY total_exec_time DESC LIMIT 20;

SELECT backend_type,object,reads,writes,fsyncs,stats_reset FROM pg_stat_io;
SELECT state,wait_event_type,count(*) FROM pg_stat_activity
WHERE backend_type='client backend' GROUP BY 1,2;
SELECT count(*) AS sessions_waiting_lock FROM pg_stat_activity WHERE wait_event_type='Lock';
COMMIT;
