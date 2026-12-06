-- part90: export one table at a time, so no single request can be killed.
-- Two functions, no data change, idempotent. Depends on part84 (the same scope
-- names and the same table sets) and part81 (scope names).
--
-- Why: part89 gave the export its own statement timeout, and the export still
-- failed. One call that reads every table of an organization in a single
-- statement is too much to ask of one request: it can be killed by the
-- statement limit, by the HTTP layer in front of the database, or by the size
-- of the answer coming back. The fix is to stop asking for everything at once.
--
-- How the app uses it: tenant_export_tables returns the table names a set of
-- scopes covers, then the app calls tenant_export_table once per name and
-- writes the parts into one CSV. Each call is small, and if one fails the
-- message names the table.
--
-- tenant_export itself is left exactly as it was, so nothing that works today
-- changes. Both new functions are super-admin only and security definer, and
-- table names are checked against a fixed list, never interpolated from the
-- caller.

create or replace function public.tenant_export_tables(p_tenant uuid, p_scopes text[])
returns text[]
language plpgsql
security definer
set search_path = public
as $$
declare
  allowed constant text[] := array['courses', 'exams', 'library', 'announcements',
                                  'enrollments', 'certificates', 'members',
                                  'reset', 'factory'];
  scoped text[] := array[]::text[];
  children text[] := array[]::text[];
  scope text;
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

  if 'factory' = any(p_scopes) then
    scoped := array['courses', 'exam_attempts', 'exams', 'questions', 'question_banks',
                    'lesson_files', 'library_items', 'library_folders', 'assignments',
                    'announcements', 'notifications', 'favorites', 'course_reviews',
                    'live_sessions', 'support_tickets', 'coupons', 'payment_requests',
                    'subscriptions', 'subscription_plans', 'invitations', 'course_staff',
                    'tenant_settings', 'tenant_memberships', 'question_marks'];
    children := array['answers', 'exam_questions', 'question_options', 'course_sections',
                      'lessons', 'course_translations', 'lesson_translations',
                      'lesson_progress', 'assignment_submissions', 'support_messages',
                      'live_attendance', 'user_roles', 'course_threads', 'course_replies'];
  else
    if 'reset' = any(p_scopes) then
      scoped := scoped || array['course_staff', 'invitations', 'tenant_memberships'];
      children := children || 'user_roles';
    end if;
    if 'members' = any(p_scopes) then
      scoped := scoped || 'tenant_memberships';
    end if;
    if 'certificates' = any(p_scopes) then
      scoped := scoped || 'certificates';
    end if;
    if 'enrollments' = any(p_scopes) then
      scoped := scoped || 'enrollments';
    end if;
    if 'announcements' = any(p_scopes) then
      scoped := scoped || 'announcements';
    end if;
    if 'library' = any(p_scopes) then
      scoped := scoped || array['library_items', 'library_folders'];
    end if;
    if 'exams' = any(p_scopes) then
      scoped := scoped || array['exam_attempts', 'exams', 'questions', 'question_banks'];
      children := children || array['answers', 'exam_questions', 'question_options'];
    end if;
    if 'courses' = any(p_scopes) then
      scoped := scoped || 'courses';
      children := children || array['course_sections', 'lessons', 'course_translations',
                                    'lesson_translations', 'lesson_progress',
                                    'exam_questions', 'answers', 'course_threads',
                                    'course_replies'];
    end if;
  end if;

  return array(select distinct unnest(scoped || children));
end;
$$;

create or replace function public.tenant_export_table(p_tenant uuid, p_table text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  q text;
  part jsonb;
  direct constant text[] := array['courses', 'exam_attempts', 'exams', 'questions',
                                  'question_banks', 'lesson_files', 'library_items',
                                  'library_folders', 'assignments', 'announcements',
                                  'notifications', 'favorites', 'course_reviews',
                                  'live_sessions', 'support_tickets', 'coupons',
                                  'payment_requests', 'subscriptions',
                                  'subscription_plans', 'invitations', 'course_staff',
                                  'tenant_settings', 'tenant_memberships',
                                  'question_marks', 'certificates', 'enrollments'];
begin
  if not public.is_super_admin() then
    raise exception 'DEKI_WIPE:not_super_admin' using errcode = 'insufficient_privilege';
  end if;
  if p_tenant is null then
    raise exception 'DEKI_WIPE:no_tenant';
  end if;

  if p_table = any(direct) then
    q := format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) '
                'from public.%I x where x.tenant_id = $1', p_table);
  elsif p_table = 'answers' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.answers x '
         'join public.exam_attempts t on t.id = x.attempt_id where t.tenant_id = $1';
  elsif p_table = 'exam_questions' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.exam_questions x '
         'join public.exams t on t.id = x.exam_id where t.tenant_id = $1';
  elsif p_table = 'question_options' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.question_options x '
         'join public.questions t on t.id = x.question_id where t.tenant_id = $1';
  elsif p_table = 'course_sections' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_sections x '
         'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'lessons' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.lessons x '
         'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'course_translations' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_translations x '
         'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'lesson_translations' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.lesson_translations x '
         'join public.lessons l on l.id = x.lesson_id '
         'join public.courses t on t.id = l.course_id where t.tenant_id = $1';
  elsif p_table = 'lesson_progress' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.lesson_progress x '
         'join public.lessons l on l.id = x.lesson_id '
         'join public.courses t on t.id = l.course_id where t.tenant_id = $1';
  elsif p_table = 'assignment_submissions' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.assignment_submissions x '
         'join public.assignments t on t.id = x.assignment_id where t.tenant_id = $1';
  elsif p_table = 'support_messages' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.support_messages x '
         'join public.support_tickets t on t.id = x.ticket_id where t.tenant_id = $1';
  elsif p_table = 'user_roles' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.user_roles x '
         'join public.roles r on r.id = x.role_id where r.tenant_id = $1';
  elsif p_table = 'course_threads' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_threads x '
         'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'course_replies' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_replies x '
         'join public.course_threads th on th.id = x.thread_id '
         'join public.courses t on t.id = th.course_id where t.tenant_id = $1';
  elsif p_table = 'live_attendance' then
    q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.live_attendance x '
         'join public.live_sessions t on t.id = x.live_id where t.tenant_id = $1';
  else
    raise exception 'DEKI_WIPE:unknown_table:%', p_table;
  end if;

  execute q into part using p_tenant;
  return coalesce(part, '[]'::jsonb);
end;
$$;

revoke all on function public.tenant_export_tables(uuid, text[]) from public, anon;
grant execute on function public.tenant_export_tables(uuid, text[]) to authenticated;

revoke all on function public.tenant_export_table(uuid, text) from public, anon;
grant execute on function public.tenant_export_table(uuid, text) to authenticated;
