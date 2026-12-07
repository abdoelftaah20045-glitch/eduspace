-- part94: coupons belong to the platform owner, not to an organization's admin.
-- Run it on its own. Idempotent. Needs part1 (is_admin / is_super_admin).
--
-- Why: the coupons rule was "any admin of that organization may manage its
-- coupons", so an organization's admin could create and change coupons for
-- their own organization. He wants that authority himself.
--
-- What still works: a student redeems a code through validate_coupon, which
-- runs as its owner, so redeeming is untouched by this. Only reading and
-- writing the coupons table itself changes.
--
-- is_platform_owner() is added so the app can hide the coupons tab from an
-- organization's admin instead of showing a screen that refuses everything.

create or replace function public.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = public
as $$ select public.is_super_admin() $$;

revoke all on function public.is_platform_owner() from public, anon;
grant execute on function public.is_platform_owner() to authenticated;

drop policy if exists coupons_admin on public.coupons;
create policy coupons_admin on public.coupons
  for all to authenticated
  using (public.is_platform_owner())
  with check (public.is_platform_owner());
