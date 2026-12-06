-- part93: the reset-admins level only removes admins and staff, and the wipe
-- checks for a recorded backup and the typed word ON THE SERVER.
-- Run it on its own. Needs part81 (tenant_wipe), part84/90 (tenant_export_tables).
-- Idempotent. Safe to run twice.
--
-- What was wrong (migration 0080):
--   1. 'reset' deleted EVERY membership except the caller's, so the button
--      labelled "reset admins" also removed students from the organization.
--      Now it removes only people who hold a role in that organization, are
--      listed as course staff, or hold the platform admin role. Students keep
--      their membership. The caller is never removed. Content is untouched.
--   2. tenant_wipe took only the tenant and the scopes, so anything able to call
--      it skipped the export and the typed word. Now it takes the typed word too
--      and refuses unless (a) the word matches (FACTORY, RESET, or the
--      organization's slug) and (b) an export for this organization was recorded
--      in the last 12 hours that covers the scopes, and no table has more rows
--      now than the export holds.
--
-- What the backup record can and cannot prove: the app writes the file on the
-- phone and tells the server how many rows of each table it wrote
-- (tenant_record_export). The server checks those counts against its own. It
-- cannot see the file, so a caller who lies about the counts passes this gate;
-- the gate stops mistakes and skipped steps, not a super admin who wants to
-- bypass it.
--
-- BREAKING, on purpose: the old two-argument tenant_wipe(uuid, text[]) is
-- dropped, because leaving it would leave the bypass. Update the app to the
-- patch that ships with this file. Until then the delete button errors out,
-- which is the safe direction. Run this file first, then take the patch.

create table if not exists public.tenant_wipe_backups (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  scopes text[] not null,
  exported jsonb not null,
  recorded_by uuid,
  recorded_at timestamptz not null default now()
);
create index if not exists tenant_wipe_backups_tenant_idx
  on public.tenant_wipe_backups (tenant_id, recorded_at desc);
alter table public.tenant_wipe_backups enable row level security;
revoke all on public.tenant_wipe_backups from public, anon, authenticated;

-- Everyone who counts as admin or staff of this organization.
create or replace function public.tenant_staff_ids(p_tenant uuid)
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct s.uid), array[]::uuid[])
  from (
    select ur.user_id as uid
    from public.user_roles ur
    join public.roles ro on ro.id = ur.role_id
    where ro.tenant_id = p_tenant
    union
    select cs.user_id from public.course_staff cs where cs.tenant_id = p_tenant
    union
    select ur.user_id
    from public.user_roles ur
    join public.roles ro on ro.id = ur.role_id
    where ro.tenant_id is null and ro.name = 'admin'
  ) s
  where s.uid is not null
$$;
revoke all on function public.tenant_staff_ids(uuid) from public, anon, authenticated;

-- The app calls this once the file is written. exported is {table: rows}.
create or replace function public.tenant_record_export(
  p_tenant uuid, p_scopes text[], p_exported jsonb
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if not public.is_super_admin() then
    raise exception 'DEKI_WIPE:not_super_admin' using errcode = 'insufficient_privilege';
  end if;
  if p_tenant is null or p_scopes is null or array_length(p_scopes, 1) is null then
    raise exception 'DEKI_WIPE:no_scopes';
  end if;
  if p_exported is null or jsonb_typeof(p_exported) <> 'object' then
    raise exception 'DEKI_WIPE:bad_export_record';
  end if;
  perform public.tenant_export_tables(p_tenant, p_scopes);  -- rejects unknown scopes
  insert into public.tenant_wipe_backups (tenant_id, scopes, exported, recorded_by)
  values (p_tenant, p_scopes, p_exported, auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.tenant_record_export(uuid, text[], jsonb) from public, anon;
grant execute on function public.tenant_record_export(uuid, text[], jsonb) to authenticated;

-- Null when a good backup exists, otherwise the reason in plain words.
create or replace function public.tenant_backup_problem(p_tenant uuid, p_scopes text[])
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  b record;
  scope text;
  t text;
  have bigint;
  want bigint;
begin
  select * into b
  from public.tenant_wipe_backups
  where tenant_id = p_tenant
    and recorded_at > now() - interval '12 hours'
    and ('factory' = any(scopes) or scopes @> p_scopes)
  order by recorded_at desc
  limit 1;
  if not found then
    return 'no export recorded in the last 12 hours that covers these scopes';
  end if;
  foreach t in array public.tenant_export_tables(p_tenant, p_scopes) loop
    if exists (
      select 1 from information_schema.columns c
      where c.table_schema = 'public' and c.table_name = t and c.column_name = 'tenant_id'
    ) then
      execute format('select count(*) from public.%I where tenant_id = $1', t)
        into have using p_tenant;
      want := coalesce((b.exported ->> t)::bigint, 0);
      if have > want then
        return format('%s has %s rows now but the export holds %s; export again',
                      t, have, want);
      end if;
    end if;
  end loop;
  return null;
end;
$$;
revoke all on function public.tenant_backup_problem(uuid, text[]) from public, anon, authenticated;

create or replace function public.tenant_wipe_counts(p_tenant uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r jsonb;
begin
  if not public.is_super_admin() then
    raise exception 'DEKI_WIPE:not_super_admin' using errcode = 'insufficient_privilege';
  end if;
  select jsonb_build_object(
    'courses', (select count(*) from public.courses where tenant_id = p_tenant),
    'exams', (select count(*) from public.exams where tenant_id = p_tenant),
    'question_banks', (select count(*) from public.question_banks where tenant_id = p_tenant),
    'questions', (select count(*) from public.questions where tenant_id = p_tenant),
    'library_items', (select count(*) from public.library_items where tenant_id = p_tenant),
    'library_folders', (select count(*) from public.library_folders where tenant_id = p_tenant),
    'announcements', (select count(*) from public.announcements where tenant_id = p_tenant),
    'enrollments', (select count(*) from public.enrollments where tenant_id = p_tenant),
    'certificates', (select count(*) from public.certificates where tenant_id = p_tenant),
    'members', (
      select count(*) from public.tenant_memberships
      where tenant_id = p_tenant
        and user_id is distinct from auth.uid()
    ),
    'staff_members', (
      select count(*) from public.tenant_memberships
      where tenant_id = p_tenant
        and user_id = any(public.tenant_staff_ids(p_tenant))
        and user_id is distinct from auth.uid()
    ),
    'tenant_roles', (
      select count(*) from public.user_roles ur
      join public.roles ro on ro.id = ur.role_id
      where ro.tenant_id = p_tenant
    ),
    'course_staff', (select count(*) from public.course_staff where tenant_id = p_tenant),
    'invitations', (select count(*) from public.invitations where tenant_id = p_tenant),
    'assignments', (select count(*) from public.assignments where tenant_id = p_tenant),
    'notifications', (select count(*) from public.notifications where tenant_id = p_tenant),
    'live_sessions', (select count(*) from public.live_sessions where tenant_id = p_tenant),
    'support_tickets', (select count(*) from public.support_tickets where tenant_id = p_tenant)
  ) into r;
  return r;
end;
$$;

create or replace function public.tenant_wipe(p_tenant uuid, p_scopes text[], p_confirm text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  out jsonb := '{}'::jsonb;
  n bigint;
  scope text;
  v_staff uuid[];
  v_word text;
  v_slug text;
  v_msg text;
  allowed constant text[] := array['courses', 'exams', 'library', 'announcements',
                                  'enrollments', 'certificates', 'members',
                                  'reset', 'factory'];
begin
  if not public.is_super_admin() then
    raise exception 'DEKI_WIPE:not_super_admin' using errcode = 'insufficient_privilege';
  end if;
  if p_tenant is null then
    raise exception 'DEKI_WIPE:no_tenant';
  end if;
  if p_scopes is null or array_length(p_scopes, 1) is null then
    raise exception 'DEKI_WIPE:no_scopes';
  end if;
  foreach scope in array p_scopes loop
    if scope <> all(allowed) then
      raise exception 'DEKI_WIPE:unknown_scope:%', scope;
    end if;
  end loop;

  -- Server-side gates. The app asks for the same things, but a caller that
  -- skips the app skips nothing here.
  select slug into v_slug from public.tenants where id = p_tenant;
  if not found then
    raise exception 'DEKI_WIPE:unknown_tenant';
  end if;
  v_word := case
    when 'factory' = any(p_scopes) then 'FACTORY'
    when 'reset' = any(p_scopes) then 'RESET'
    when btrim(coalesce(v_slug, '')) = '' then 'DELETE'
    else btrim(v_slug)
  end;
  if btrim(coalesce(p_confirm, '')) is distinct from v_word then
    raise exception 'DEKI_WIPE:confirmation_mismatch';
  end if;
  v_msg := public.tenant_backup_problem(p_tenant, p_scopes);
  if v_msg is not null then
    raise exception 'DEKI_WIPE:no_backup:%', v_msg;
  end if;

  -- factory reset swallows every other level
  if 'factory' = any(p_scopes) then
    delete from public.exam_attempts where tenant_id = p_tenant;
    delete from public.exams where tenant_id = p_tenant;
    delete from public.questions where tenant_id = p_tenant;
    delete from public.question_banks where tenant_id = p_tenant;
    delete from public.courses where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('courses', n);

    delete from public.lesson_files where tenant_id = p_tenant;
    delete from public.library_items where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('library_items', n);
    delete from public.library_folders where tenant_id = p_tenant;
    delete from public.assignments where tenant_id = p_tenant;
    delete from public.announcements where tenant_id = p_tenant;
    delete from public.notifications where tenant_id = p_tenant;
    delete from public.favorites where tenant_id = p_tenant;
    delete from public.course_reviews where tenant_id = p_tenant;
    delete from public.live_sessions where tenant_id = p_tenant;
    delete from public.support_tickets where tenant_id = p_tenant;
    delete from public.coupons where tenant_id = p_tenant;
    delete from public.payment_requests where tenant_id = p_tenant;
    delete from public.subscriptions where tenant_id = p_tenant;
    delete from public.subscription_plans where tenant_id = p_tenant;
    delete from public.invitations where tenant_id = p_tenant;
    delete from public.course_staff where tenant_id = p_tenant;
    delete from public.tenant_settings where tenant_id = p_tenant;

    -- memberships and tenant roles, but never the caller's own seat
    delete from public.user_roles ur
    using public.roles ro
    where ro.id = ur.role_id
      and ro.tenant_id = p_tenant;
    delete from public.tenant_memberships
    where tenant_id = p_tenant
      and user_id is distinct from auth.uid();
    get diagnostics n = row_count;
    out := out || jsonb_build_object('members', n);
    out := out || jsonb_build_object('factory', 1);
    return out;
  end if;

  -- level 2: reset the ADMINS and staff, keep the content and the students.
  -- Who counts as staff is decided first, before the role and staff rows that
  -- say so are deleted. A student has none of them and keeps the membership.
  if 'reset' = any(p_scopes) then
    v_staff := public.tenant_staff_ids(p_tenant);
    delete from public.course_staff where tenant_id = p_tenant;
    delete from public.invitations where tenant_id = p_tenant;
    delete from public.user_roles ur
    using public.roles ro
    where ro.id = ur.role_id
      and ro.tenant_id = p_tenant;
    delete from public.tenant_memberships
    where tenant_id = p_tenant
      and user_id = any(v_staff)
      and user_id is distinct from auth.uid();
    get diagnostics n = row_count;
    out := out || jsonb_build_object('staff_members', n);
    out := out || jsonb_build_object('reset', 1);
  end if;

  -- members: memberships only, never the login account itself
  if 'members' = any(p_scopes) then
    delete from public.tenant_memberships
    where tenant_id = p_tenant
      and user_id is distinct from auth.uid();
    get diagnostics n = row_count;
    out := out || jsonb_build_object('members', n);
  end if;

  if 'certificates' = any(p_scopes) then
    delete from public.certificates where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('certificates', n);
  end if;

  if 'enrollments' = any(p_scopes) then
    delete from public.enrollments where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('enrollments', n);
  end if;

  if 'announcements' = any(p_scopes) then
    delete from public.announcements where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('announcements', n);
  end if;

  if 'library' = any(p_scopes) then
    delete from public.library_items where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('library_items', n);
    delete from public.library_folders where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('library_folders', n);
  end if;

  -- attempts and questions before the exams that own them
  if 'exams' = any(p_scopes) then
    delete from public.exam_attempts where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('exam_attempts', n);
    delete from public.exams where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('exams', n);
    delete from public.questions where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('questions', n);
    delete from public.question_banks where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('question_banks', n);
  end if;

  -- courses last: the cascade takes its own sections, lessons, files, exams,
  -- enrollments and certificates with it
  if 'courses' = any(p_scopes) then
    delete from public.courses where tenant_id = p_tenant;
    get diagnostics n = row_count;
    out := out || jsonb_build_object('courses', n);
  end if;

  return out;
end;
$$;

alter function public.tenant_wipe_counts(uuid) set statement_timeout = '120s';
alter function public.tenant_wipe(uuid, text[], text) set statement_timeout = '300s';

drop function if exists public.tenant_wipe(uuid, text[]);
revoke all on function public.tenant_wipe(uuid, text[], text) from public, anon;
grant execute on function public.tenant_wipe(uuid, text[], text) to authenticated;
revoke all on function public.tenant_wipe_counts(uuid) from public, anon;
grant execute on function public.tenant_wipe_counts(uuid) to authenticated;
