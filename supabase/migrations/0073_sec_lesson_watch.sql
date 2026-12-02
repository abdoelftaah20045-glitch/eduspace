-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 8 of 8
-- Fixes: the lesson_watch table (raw per-second watch ranges) has RLS enabled
-- but no read policy anywhere, while the app reads it directly to restore a
-- student's watch progress when reopening a lesson. This adds the missing
-- policy: each student reads only their own rows; platform admins read all.
-- Safe to run more than once. No app change needed.

alter table public.lesson_watch enable row level security;

drop policy if exists lesson_watch_own on public.lesson_watch;
create policy lesson_watch_own on public.lesson_watch
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- Check: must return true after running.
select (select count(*) from pg_policies
         where schemaname = 'public' and tablename = 'lesson_watch'
           and policyname = 'lesson_watch_own') = 1 as lesson_watch_policy_on;
