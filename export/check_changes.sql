-- check_changes.sql: which Snowflake objects changed after each workspace's last data export.
-- Used on 2026-12-18 to decide what a fresh export adds (value-add review). Rerun before the next export.
-- Last export build times: ATP524 -> results/2026-11-26 (unstructured day 2 lab) and results/2026-12-18;
-- ATP524_HW1 -> results/hw1/export_2026-11-30 (unstructured day 2 lab);
-- ATP524_PRIVATE -> results/export_2026-12-18 (this workspace).
SELECT table_schema, table_name, table_type, row_count, created, last_altered
FROM BOOTCAMP.INFORMATION_SCHEMA.TABLES
WHERE (table_schema = 'ATP524'         AND last_altered > '2026-12-18 00:00:00 +0000'::TIMESTAMP_TZ)
   OR (table_schema = 'ATP524_HW1'     AND last_altered > '2026-11-30 10:18:09 -0800'::TIMESTAMP_TZ)
   OR (table_schema = 'ATP524_PRIVATE' AND last_altered > '2026-12-18 00:00:00 +0000'::TIMESTAMP_TZ)
ORDER BY table_schema, last_altered;
