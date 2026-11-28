-- Daily video health check. Run once in the SQL editor, BEFORE deploying the
-- video-health function. Lessons whose YouTube video is removed/private are
-- hidden automatically (is_hidden + auto_hidden) and restored when the video
-- works again. Embed-blocked videos are never touched. Nothing is deleted.
create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

alter table public.lessons add column if not exists auto_hidden boolean not null default false;
alter table public.lessons add column if not exists health_checked_at timestamptz;

create table if not exists public.video_health_runs (
  id uuid primary key default gen_random_uuid(),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  checked int not null default 0,
  hidden int not null default 0,
  restored int not null default 0,
  embed_blocked int not null default 0
);
alter table public.video_health_runs enable row level security;
drop policy if exists video_health_runs_admin on public.video_health_runs;
create policy video_health_runs_admin on public.video_health_runs
  for select using (public.is_admin());

create or replace function public.video_health_kick()
returns void
language plpgsql security definer set search_path = public, extensions
as $$
declare s text;
begin
  select secret into s from public.quiz_auto_secret limit 1;
  perform net.http_post(
    url := 'https://jyzfyaparlmokiebewdl.supabase.co/functions/v1/video-health',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-health-secret', coalesce(s, '')),
    body := '{}'::jsonb,
    timeout_milliseconds := 5000
  );
end;
$$;
revoke all on function public.video_health_kick() from public, anon, authenticated;

-- "Run now" from the admin screen (owner/admin only).
create or replace function public.video_health_run_now()
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  perform public.video_health_kick();
end;
$$;
grant execute on function public.video_health_run_now() to authenticated;

select cron.unschedule('video-health-daily')
  where exists (select 1 from cron.job where jobname = 'video-health-daily');
select cron.schedule('video-health-daily', '30 3 * * *', $$select public.video_health_kick()$$);
