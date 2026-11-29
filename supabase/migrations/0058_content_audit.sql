-- Full audit (فحص شامل) for courses, books, assignments and exams.
-- Run once in the SQL editor, BEFORE deploying the content-audit function.
-- The audit only REPORTS; nothing is changed or deleted by the server.
create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron;

create table if not exists public.audit_runs (
  kind text primary key check (kind in ('course','book','assignment','exam')),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  checked int not null default 0,
  problems int not null default 0
);
create table if not exists public.audit_findings (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('course','book','assignment','exam')),
  item_id text not null,
  item_label text not null default '',
  code text not null,
  severity text not null default 'warn' check (severity in ('error','warn','info')),
  reason text not null default '',
  found_at timestamptz not null default now()
);
create index if not exists audit_findings_kind_idx on public.audit_findings (kind, item_id);

alter table public.audit_runs enable row level security;
alter table public.audit_findings enable row level security;
drop policy if exists audit_runs_admin on public.audit_runs;
create policy audit_runs_admin on public.audit_runs for select using (public.is_admin());
drop policy if exists audit_findings_admin on public.audit_findings;
create policy audit_findings_admin on public.audit_findings for select using (public.is_admin());
-- admins may clear a finding they fixed by hand
drop policy if exists audit_findings_admin_del on public.audit_findings;
create policy audit_findings_admin_del on public.audit_findings for delete using (public.is_admin());

create or replace function public.content_audit_kick(p_kind text default null)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
declare s text; k text;
begin
  select secret into s from public.quiz_auto_secret limit 1;
  for k in select unnest(case when p_kind is null then array['course','book','assignment','exam'] else array[p_kind] end) loop
    perform net.http_post(
      url := 'https://jyzfyaparlmokiebewdl.supabase.co/functions/v1/content-audit',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-audit-secret', coalesce(s, '')),
      body := jsonb_build_object('kind', k),
      timeout_milliseconds := 5000
    );
  end loop;
end;
$$;
revoke all on function public.content_audit_kick(text) from public, anon, authenticated;

create or replace function public.content_audit_run_now(p_kind text)
returns void
language plpgsql security definer set search_path = public, extensions
as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if p_kind not in ('course','book','assignment','exam') then raise exception 'bad kind'; end if;
  perform public.content_audit_kick(p_kind);
end;
$$;
grant execute on function public.content_audit_run_now(text) to authenticated;

select cron.unschedule('content-audit-daily')
  where exists (select 1 from cron.job where jobname = 'content-audit-daily');
select cron.schedule('content-audit-daily', '0 4 * * *', $$select public.content_audit_kick(null)$$);
