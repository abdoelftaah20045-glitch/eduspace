-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 6 of 7
-- Closes: a student could insert a payment_requests row directly with any
-- amount (e.g. 0.01 for an expensive course), bypassing submit_payment's
-- server-side price calculation, hoping the admin approves without checking.
-- What it does:
--   1. Removes the direct-insert policy, so payment requests can only be
--      created through the submit_payment RPC (or by an admin).
--   2. A BEFORE INSERT trigger recomputes amount from the course price and
--      the coupon on the server, and forces user_id / status / tenant_id to
--      safe values no matter who inserts.
-- Safe to run more than once.
-- No app change needed (the app already uses submit_payment).

create or replace function public.guard_payment_insert()
returns trigger
language plpgsql
as $$
declare
  tid uuid;
  price numeric;
  v record;
begin
  select c.tenant_id, c.price into tid, price
  from public.courses c where c.id = new.course_id;
  if tid is null then
    raise exception 'course not found';
  end if;

  new.user_id := auth.uid();
  new.tenant_id := tid;
  new.status := 'pending';
  new.reviewed_by := null;
  new.reviewed_at := null;
  new.admin_note := null;

  new.amount := coalesce(price, 0);
  if new.coupon_code is not null and length(trim(new.coupon_code)) > 0 then
    select * into v from public.validate_coupon(new.coupon_code, new.course_id);
    if v.ok then
      new.amount := v.final_price;
      new.coupon_code := trim(new.coupon_code);
    else
      new.coupon_code := null;
    end if;
  else
    new.coupon_code := null;
  end if;
  return new;
end;
$$;

drop trigger if exists payment_requests_guard on public.payment_requests;
create trigger payment_requests_guard
  before insert on public.payment_requests
  for each row execute function public.guard_payment_insert();

-- Direct student inserts are gone; submit_payment (security definer) keeps working.
drop policy if exists pay_insert on public.payment_requests;

-- Check: zero direct-insert policies left, trigger present.
select
  (select count(*) from pg_policies
     where schemaname = 'public' and tablename = 'payment_requests'
       and policyname = 'pay_insert') = 0 as direct_insert_gone,
  (select count(*) from pg_trigger t
     join pg_class c on c.oid = t.tgrelid
     where c.relname = 'payment_requests' and t.tgname = 'payment_requests_guard') = 1 as trigger_on;
