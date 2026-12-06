-- part82: only a platform super admin can change an organization's plan.
-- Idempotent, one trigger. Depends on part80 (tenants.plan_id) being run.
--
-- Why this file exists: part80 put plan_id on the tenants row, and the tenants
-- row is writable by a tenant's own admin (policy tenants_admin_update from
-- 0020). Without this guard, a tenant admin could move himself to a bigger plan
-- or clear the plan entirely and give himself unlimited seats, which would make
-- every limit in part80 decorative. This closes that.
--
-- Nothing else on the tenants row is restricted; a tenant admin still edits
-- name and invite code as before.

create or replace function public.guard_tenant_plan()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.plan_id is distinct from old.plan_id and not public.is_super_admin() then
    raise exception 'DEKI_PLAN:super_admin_only' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

drop trigger if exists tenants_plan_guard on public.tenants;
create trigger tenants_plan_guard
  before update on public.tenants
  for each row execute function public.guard_tenant_plan();
