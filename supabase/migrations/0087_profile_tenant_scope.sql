-- part88: an organization admin can only read and update the profiles of their
-- own people. Idempotent. Standalone: needs nothing from part86 or part87.
--
-- The leak: profiles_select_own allows "my own row or is_admin()", and
-- profiles_update_admin allows an update by is_admin(). is_admin() has no
-- organization in it (0001_init.sql:91), so the admin of any one organization
-- could read every student on the platform - name, email, phone, birth date -
-- and update those rows. Same family of bug as part86.
--
-- The new rule:
--   read a profile when it is my own row, or I am the platform super admin, or
--     the person is a member of an organization I administer, or
--     the person is enrolled in a course of an organization I administer
--     (an admin can grant an enrollment across organizations, and that admin
--     must still see who they granted it to)
--   update a profile when I am the platform super admin, or the person is a
--     member of an organization I administer
--   Everyone else keeps exactly what they had: students still read only their
--     own row, unchanged from today.
--
-- lookup_user_by_email is the replacement for the app's direct profile read
-- when an admin grants access to someone who is not a member yet. It returns
-- only the id and the name, and only to a caller who administers at least one
-- organization. Granting by email keeps working without handing over every
-- profile on the platform.
--
-- Run order: after part86 and part87. Re-running it is safe. Nothing earlier
-- reverts it.
-- App: needs the build that calls lookup_user_by_email (it falls back to the
-- old read when the function is absent, so either order works).

-- ---------- helpers ----------

create or replace function public.can_admin_profile(p_user uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select public.is_super_admin()
     or exists (
       select 1
       from public.tenant_memberships m
       where m.user_id = p_user
         and public.is_tenant_admin(m.tenant_id)
     )
$$;

create or replace function public.can_see_profile(p_user uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select auth.uid() = p_user
     or public.can_admin_profile(p_user)
     or exists (
       select 1
       from public.enrollments e
       where e.user_id = p_user
         and public.is_tenant_admin(e.tenant_id)
     )
$$;

create or replace function public.is_tenant_administrator()
returns boolean
language sql stable security definer set search_path = public
as $$
  select public.is_super_admin()
     or exists (
       select 1
       from public.tenant_memberships m
       where m.user_id = auth.uid()
         and public.is_tenant_admin(m.tenant_id)
     )
$$;

-- ---------- profiles: read ----------

drop policy if exists profiles_select_own on public.profiles;
create policy profiles_select_own on public.profiles
  for select using (public.can_see_profile(id));

-- ---------- profiles: admin update ----------

drop policy if exists profiles_update_admin on public.profiles;
create policy profiles_update_admin on public.profiles
  for update using (public.can_admin_profile(id));

-- ---------- email lookup for granting access ----------

create or replace function public.lookup_user_by_email(p_email text)
returns table (id uuid, full_name text)
language sql stable security definer set search_path = public
as $$
  select p.id, p.full_name
  from public.profiles p
  where lower(p.email) = lower(trim(p_email))
    and public.is_tenant_administrator()
  limit 1
$$;

grant execute on function public.lookup_user_by_email(text) to authenticated;
