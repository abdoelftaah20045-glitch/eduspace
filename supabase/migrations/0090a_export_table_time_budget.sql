-- part91a: give the per-table export functions a real time budget.
-- Two statements, no data change, idempotent, cannot fail on data.
--
-- What happened: part89 gave tenant_export its own statement_timeout, but the
-- two functions part90 added were created without one, so every per-table call
-- ran on the API role's small default limit. The export now names the table
-- that died: درس, meaning the lessons table. A single table of a few thousand
-- rows through a join should never take minutes, so the limit, not the work,
-- is what killed it.
--
-- Run this file first. part91b adds row paging on top; this half alone should
-- already let a per-table export finish.

alter function public.tenant_export_table(uuid, text) set statement_timeout = '180s';

alter function public.tenant_export_tables(uuid, text[]) set statement_timeout = '60s';
