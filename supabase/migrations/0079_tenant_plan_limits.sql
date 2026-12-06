-- part80: tenant plans and the limits that come with them (SaaS step 2).
-- Idempotent. Depends on part75 (platform_plans, migration 0076) being run first.
-- Without this file the app still works: tenants have no plan, nothing is limited,
-- and the super-admin screens say "no plan" instead of failing.
--
-- What it adds:
--   1. tenants.plan_id - which plan an organization is on.
--   2. tenant_limits(tenant) - the plan's limits, readable by the tenant's own admins.
--   3. tenant_usage(tenant)  - current students / staff / library bytes.
--   4. Three triggers that refuse to go over a limit on the server, so a limit
--      cannot be dodged by calling the API directly.
--
-- How the numbers are counted (say this out loud, it is a choice):
--   students = distinct users enrolled in any course of that tenant.
--   staff    = active memberships minus the users already counted as students.
--   storage  = sum of library_items.size_bytes (books and files in the library).
--              Lesson attachments have no size column, so they are NOT counted.

alter table public.tenants
  add column if not exists plan_id uuid references public.platform_plans (id) on delete set null;

-- Limits for one tenant. Null means unlimited (or no plan at all).
create or replace function public.tenant_limits(p_tenant uuid)
returns table (plan_name text, max_students int, max_staff int, max_storage_gb int)
language sql
stable
security definer
set search_path = public
as $$
  select p.name, p.max_students, p.max_staff, p.max_storage_gb
  from public.tenants t
  left join public.platform_plans p on p.id = t.plan_id
  where t.id = p_tenant
    and (public.is_super_admin() or public.is_tenant_member(p_tenant));
$$;

-- What the tenant is using right now.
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
    select coalesce(sum(li.size_bytes), 0)::bigint as b
    from public.library_items li
    where li.tenant_id = p_tenant
  )
  select stu.n, stf.n, stor.b
  from stu, stf, stor
  where public.is_super_admin() or public.is_tenant_member(p_tenant);
$$;

-- One limit of one tenant, or null when the tenant has no active plan.
create or replace function public.tenant_limit_value(p_tenant uuid, p_kind text)
returns int
language sql
stable
security definer
set search_path = public
as $$
  select case p_kind
           when 'students' then p.max_students
           when 'staff' then p.max_staff
           when 'storage_gb' then p.max_storage_gb
         end
  from public.tenants t
  join public.platform_plans p on p.id = t.plan_id
  where t.id = p_tenant
    and p.active;
$$;

-- A student seat is one distinct enrolled user. Enrolling an existing student
-- in a second course is free; a brand new user is a new seat.
create or replace function public.enforce_student_seat()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  lim int;
  used int;
begin
  lim := public.tenant_limit_value(new.tenant_id, 'students');
  if lim is null then
    return new;
  end if;
  if exists (
    select 1 from public.enrollments e
    where e.tenant_id = new.tenant_id and e.user_id = new.user_id
  ) then
    return new;
  end if;
  select count(distinct e.user_id) into used
  from public.enrollments e
  where e.tenant_id = new.tenant_id;
  if used >= lim then
    raise exception 'DEKI_LIMIT:students:%', lim using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists enrollments_seat_limit on public.enrollments;
create trigger enrollments_seat_limit
  before insert on public.enrollments
  for each row execute function public.enforce_student_seat();

-- A staff seat is an active membership that is not already a student seat.
create or replace function public.enforce_staff_seat()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  lim int;
  used int;
begin
  if new.status <> 'active' then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status = 'active' then
    return new;
  end if;
  lim := public.tenant_limit_value(new.tenant_id, 'staff');
  if lim is null then
    return new;
  end if;
  if exists (
    select 1 from public.enrollments e
    where e.tenant_id = new.tenant_id and e.user_id = new.user_id
  ) then
    return new;
  end if;
  select count(*) into used
  from public.tenant_memberships m
  where m.tenant_id = new.tenant_id
    and m.status = 'active'
    and not exists (
      select 1 from public.enrollments e2
      where e2.tenant_id = new.tenant_id and e2.user_id = m.user_id
    );
  if used >= lim then
    raise exception 'DEKI_LIMIT:staff:%', lim using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists memberships_staff_limit on public.tenant_memberships;
create trigger memberships_staff_limit
  before insert or update of status on public.tenant_memberships
  for each row execute function public.enforce_staff_seat();

-- Library bytes, checked on every upload that carries a size.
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
  select coalesce(sum(li.size_bytes), 0) into used
  from public.library_items li
  where li.tenant_id = new.tenant_id
    and li.id is distinct from new.id;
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

revoke all on function public.tenant_limits(uuid) from public, anon;
revoke all on function public.tenant_usage(uuid) from public, anon;
grant execute on function public.tenant_limits(uuid) to authenticated;
grant execute on function public.tenant_usage(uuid) to authenticated;
