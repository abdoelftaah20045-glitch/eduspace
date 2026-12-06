-- part81: guarded delete for the super-admin danger zone, in three levels.
-- Idempotent, two functions, no new tables. Depends on nothing new.
--
-- Levels (ordered by blast radius):
--   content scopes : 'courses', 'exams', 'library', 'announcements',
--                    'enrollments', 'certificates', 'members'
--   'reset'        : remove the organization's admins and staff and their links,
--                    leave every course, exam, book and student record in place
--   'factory'      : everything back to a fresh install for that organization
--
-- Safety rules baked in here, not only in the app:
--   * Both functions are security definer and raise unless public.is_super_admin().
--   * They never touch platform_plans, saas_invoices, super_admins, profiles or
--     auth.users. Deleting a login is an Admin API call, not SQL, so it is out of scope.
--   * The caller's own membership is never deleted, in any level, so a super admin
--     cannot lock himself out of the organization he is standing in.
--   * The tenant row itself survives a factory reset, so the app still has a
--     tenant to open and an admin can rebuild from scratch.
--   * admin_activity_logs is kept on purpose: it is the record of who did what,
--     not content. Say so before wiping.
--   * Delete order is children first, so foreign keys never half-fail.
--
-- Wiping courses also removes that course's sections, lessons, files, exams,
-- enrollments and certificates, because the database cascades them. The app says
-- so before it deletes anything.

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

create or replace function public.tenant_wipe(p_tenant uuid, p_scopes text[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  out jsonb := '{}'::jsonb;
  n bigint;
  scope text;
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

  -- level 2: reset the people, keep the content
  if 'reset' = any(p_scopes) then
    delete from public.course_staff where tenant_id = p_tenant;
    delete from public.invitations where tenant_id = p_tenant;
    delete from public.user_roles ur
    using public.roles ro
    where ro.id = ur.role_id
      and ro.tenant_id = p_tenant;
    delete from public.tenant_memberships
    where tenant_id = p_tenant
      and user_id is distinct from auth.uid();
    get diagnostics n = row_count;
    out := out || jsonb_build_object('members', n);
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

revoke all on function public.tenant_wipe_counts(uuid) from public, anon;
revoke all on function public.tenant_wipe(uuid, text[]) from public, anon;
grant execute on function public.tenant_wipe_counts(uuid) to authenticated;
grant execute on function public.tenant_wipe(uuid, text[]) to authenticated;
