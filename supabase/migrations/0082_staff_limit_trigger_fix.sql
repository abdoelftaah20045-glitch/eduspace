-- part83: fixes one line in the staff-seat trigger from part80.
-- Idempotent, replaces one function and its trigger. Depends on part80.
--
-- Why: the trigger from part80 read the OLD row inside a single AND expression:
--   if tg_op = 'UPDATE' and old.status = 'active' then ...
-- On an INSERT there is no OLD row, and PostgreSQL does not promise to evaluate
-- AND left-to-right, so that line can raise "record old is not assigned yet"
-- on every insert into tenant_memberships. That would have made adding a member
-- fail outright for any organization with a plan. This version tests the
-- operation first and only then looks at OLD, so an insert can never touch it.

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
  if tg_op = 'UPDATE' then
    if old.status = 'active' then
      return new;
    end if;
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
