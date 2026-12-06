-- part84: the export that the danger zone writes before it deletes anything.
-- Idempotent, one function. Depends on part81 (tenant_wipe, for the same scope
-- names) and part80 (only for the limits, not used here).
--
-- Why this file exists: the app used to build the export with its own selects,
-- and row level security decides what those selects return. Two problems with
-- that:
--   1. `questions` stopped being readable by a platform super admin in 0066,
--      which replaced the policy with an is_admin() one. The export came back
--      empty while the server counted real rows, so the "is the export
--      complete" check could never pass and the delete was locked forever.
--   2. Children that the database deletes by cascade (answers, options,
--      sections, lessons, submissions, ticket replies, attendance) were never
--      in the export at all, so "export first" quietly meant "export part of
--      it".
--
-- This function is security definer and super-admin only, so it returns exactly
-- what the matching wipe would remove, children included, whatever the read
-- policies say. Table names are whitelisted, never interpolated from the
-- caller, and the tenant id is always passed as a parameter.

create or replace function public.tenant_export(p_tenant uuid, p_scopes text[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  out jsonb := '{}'::jsonb;
  part jsonb;
  scope text;
  tbl text;
  q text;
  allowed constant text[] := array['courses', 'exams', 'library', 'announcements',
                                  'enrollments', 'certificates', 'members',
                                  'reset', 'factory'];
  scoped text[] := array[]::text[];
  children text[] := array[]::text[];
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

  scoped := array(select distinct unnest(scoped));
  children := array(select distinct unnest(children));

  -- Tables that carry tenant_id themselves.
  foreach tbl in array scoped loop
    q := format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) '
                'from public.%I x where x.tenant_id = $1', tbl);
    execute q into part using p_tenant;
    out := out || jsonb_build_object(tbl, part);
  end loop;

  -- Tables that are reached through their parent.
  foreach tbl in array children loop
    case tbl
      when 'answers' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.answers x '
             'join public.exam_attempts t on t.id = x.attempt_id where t.tenant_id = $1';
      when 'exam_questions' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.exam_questions x '
             'join public.exams t on t.id = x.exam_id where t.tenant_id = $1';
      when 'question_options' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.question_options x '
             'join public.questions t on t.id = x.question_id where t.tenant_id = $1';
      when 'course_sections' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_sections x '
             'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
      when 'lessons' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.lessons x '
             'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
      when 'course_translations' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_translations x '
             'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
      when 'lesson_translations' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.lesson_translations x '
             'join public.lessons l on l.id = x.lesson_id '
             'join public.courses t on t.id = l.course_id where t.tenant_id = $1';
      when 'lesson_progress' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.lesson_progress x '
             'join public.lessons l on l.id = x.lesson_id '
             'join public.courses t on t.id = l.course_id where t.tenant_id = $1';
      when 'assignment_submissions' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.assignment_submissions x '
             'join public.assignments t on t.id = x.assignment_id where t.tenant_id = $1';
      when 'support_messages' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.support_messages x '
             'join public.support_tickets t on t.id = x.ticket_id where t.tenant_id = $1';
      when 'user_roles' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.user_roles x '
             'join public.roles r on r.id = x.role_id where r.tenant_id = $1';
      when 'course_threads' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_threads x '
             'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
      when 'course_replies' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.course_replies x '
             'join public.course_threads th on th.id = x.thread_id '
             'join public.courses t on t.id = th.course_id where t.tenant_id = $1';
      when 'live_attendance' then
        q := 'select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) from public.live_attendance x '
             'join public.live_sessions t on t.id = x.live_id where t.tenant_id = $1';
      else
        continue;
    end case;
    execute q into part using p_tenant;
    out := out || jsonb_build_object(tbl, part);
  end loop;

  return out;
end;
$$;

revoke all on function public.tenant_export(uuid, text[]) from public, anon;
grant execute on function public.tenant_export(uuid, text[]) to authenticated;
