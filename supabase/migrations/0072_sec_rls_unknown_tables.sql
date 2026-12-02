-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 7 of 7
-- Closes: two tables used by the Edge Functions (playlist_jobs for YouTube
-- imports, quiz_auto_secret holding the shared cron secret) are not created
-- anywhere in the repo, so their RLS state is unknown. If RLS is off or
-- permissive, any signed-in user could start imports (burning the YouTube
-- API quota) or read the cron secret and call the admin functions directly.
-- What it does (worst-case lock-down):
--   - playlist_jobs: RLS on; org admins manage their org's jobs; the creator
--     can read their own jobs. The cron path uses the service role and the
--     import RPCs are security definer, so both keep working.
--   - quiz_auto_secret: RLS on with NO policies for app users, and table
--     grants revoked from anon/authenticated. Only the service role and
--     security-definer database functions can read it.
-- Both blocks skip with a notice if the table does not exist.
-- Safe to run more than once.
-- No app change needed.

do $$
begin
  if to_regclass('public.playlist_jobs') is null then
    raise notice 'playlist_jobs not found - skipped';
    return;
  end if;

  execute 'alter table public.playlist_jobs enable row level security';

  execute 'drop policy if exists playlist_jobs_admin on public.playlist_jobs';
  execute 'create policy playlist_jobs_admin on public.playlist_jobs
             for all to authenticated
             using (public.is_tenant_admin(tenant_id) or public.is_admin() or public.is_super_admin())
             with check (public.is_tenant_admin(tenant_id) or public.is_admin() or public.is_super_admin())';

  execute 'drop policy if exists playlist_jobs_creator_read on public.playlist_jobs';
  execute 'create policy playlist_jobs_creator_read on public.playlist_jobs
             for select to authenticated
             using (created_by = auth.uid())';
end $$;

do $$
begin
  if to_regclass('public.quiz_auto_secret') is null then
    raise notice 'quiz_auto_secret not found - skipped';
    return;
  end if;

  execute 'alter table public.quiz_auto_secret enable row level security';
  execute 'revoke all on public.quiz_auto_secret from anon, authenticated';
end $$;

-- Check: relrowsecurity must be true for both tables (when they exist).
select c.relname as table_name, c.relrowsecurity as rls_on
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in ('playlist_jobs', 'quiz_auto_secret')
order by c.relname;
