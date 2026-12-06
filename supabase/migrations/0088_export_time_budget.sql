-- part89: the export and the delete get their own time budget.
-- Three statements, no data change, idempotent. Depends on part81 (the wipe
-- functions) and part84 (the export function).
--
-- What went wrong: صدّر نسخة failed with "canceling statement due to statement
-- timeout". The export ran inside the caller's limit, which on the API role is
-- far below what a full export needs, so the function was killed part way. The
-- delete then stayed locked, which is the worst place to leave an owner: the
-- screen says "export first" and the export cannot finish.
--
-- The fix is a per-function setting. A function's own statement_timeout
-- overrides the role's, so the export gets the time it needs and nothing else
-- on the platform changes. The delete gets the same treatment because a wipe of
-- a large organization can also run long.
--
-- Run this whole file at once: three statements, no tables returned.

alter function public.tenant_export(uuid, text[]) set statement_timeout = '300s';

alter function public.tenant_wipe_counts(uuid) set statement_timeout = '120s';

alter function public.tenant_wipe(uuid, text[]) set statement_timeout = '300s';
