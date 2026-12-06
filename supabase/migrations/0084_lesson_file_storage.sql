-- part85: lesson attachments count toward the organization's storage limit.
-- Idempotent, replaces two functions and adds one column plus one trigger.
-- Depends on part80 (the limit functions and the library trigger).
--
-- Why: part80 counted only library_items.size_bytes, because lesson_files had
-- no size column at all. That made the storage limit a cap on half the upload
-- paths, which is not a cap. This adds the column, sums both tables in the usage
-- figure, and puts the same refusal trigger on lesson_files.
--
-- After this, "storage" means: the library plus the files attached to lessons.
-- Nothing else in the database carries a size, so nothing else is counted.

alter table public.lesson_files
  add column if not exists size_bytes bigint
    check (size_bytes is null or size_bytes >= 0);

-- What the tenant is using right now (students, staff, bytes).
create or replace function public.tenant_usage(p_tenant uuid)
returns table (students int, staff int, storage_bytes bigint)
language sql
stable
security definer
set search_path = public
as $$
  with stu as (
    select count(distinct e.user_id)::int as n
    from public.enrollments e
    where e.tenant_id = p_tenant
  ), stf as (
    select count(*)::int as n
    from public.tenant_memberships m
    where m.tenant_id = p_tenant
      and m.status = 'active'
      and not exists (
        select 1 from public.enrollments e2
        where e2.tenant_id = p_tenant and e2.user_id = m.user_id
      )
  ), stor as (
    select (
      coalesce((select sum(li.size_bytes) from public.library_items li
                where li.tenant_id = p_tenant), 0)
      + coalesce((select sum(lf.size_bytes) from public.lesson_files lf
                  where lf.tenant_id = p_tenant), 0)
    )::bigint as b
  )
  select stu.n, stf.n, stor.b
  from stu, stf, stor
  where public.is_super_admin() or public.is_tenant_member(p_tenant);
$$;

-- The same cap, now counting both tables, and able to tell which row is the
-- one being written so an edit does not count itself twice.
create or replace function public.enforce_storage_cap()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  lim_gb int;
  used bigint;
  add_bytes bigint;
begin
  lim_gb := public.tenant_limit_value(new.tenant_id, 'storage_gb');
  if lim_gb is null then
    return new;
  end if;
  add_bytes := coalesce(new.size_bytes, 0);
  if add_bytes <= 0 then
    return new;
  end if;
  select coalesce(sum(x.b), 0) into used
  from (
    select sum(li.size_bytes) as b
    from public.library_items li
    where li.tenant_id = new.tenant_id
      and (tg_table_name <> 'library_items' or li.id is distinct from new.id)
    union all
    select sum(lf.size_bytes) as b
    from public.lesson_files lf
    where lf.tenant_id = new.tenant_id
      and (tg_table_name <> 'lesson_files' or lf.id is distinct from new.id)
  ) x;
  if used + add_bytes > lim_gb::bigint * 1073741824 then
    raise exception 'DEKI_LIMIT:storage:%', lim_gb using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists library_storage_cap on public.library_items;
create trigger library_storage_cap
  before insert or update of size_bytes on public.library_items
  for each row execute function public.enforce_storage_cap();

drop trigger if exists lesson_files_storage_cap on public.lesson_files;
create trigger lesson_files_storage_cap
  before insert or update of size_bytes on public.lesson_files
  for each row execute function public.enforce_storage_cap();
