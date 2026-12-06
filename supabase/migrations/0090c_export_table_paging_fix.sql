-- part91c: fixes the paging function from part91b.
-- One function, no data change, idempotent. Run after part91a and part91b.
--
-- part91b put the ORDER BY and the LIMIT outside the aggregate. Postgres rejects
-- that with 42803 ("column x.* must appear in the GROUP BY clause"), and LIMIT
-- there would also have bounded the aggregate's single output row instead of the
-- rows being read, so paging never worked. Both now sit inside the subquery, and
-- the ordering names that subquery's alias. The function name and arguments are
-- unchanged, so no app patch is needed for this fix.
--
-- part91a gives each per-table call 180 seconds. This is the belt to that
-- brace: even a table with hundreds of thousands of rows is read a page at a
-- time, so neither the statement limit nor the HTTP layer in front of the
-- database can be reached, whatever the size of the organization.
--
-- The app asks for pages of a few hundred rows and stops when a page comes
-- back short or empty. Ordering is by id when the table has one, otherwise by
-- the row itself, so pages never overlap or skip a row.
--
-- tenant_export_table and tenant_export are untouched, so the app still has a
-- working path on a database that only has part90.

create or replace function public.tenant_export_table_page(
  p_tenant uuid, p_table text, p_offset int, p_limit int)
returns jsonb
language plpgsql
security definer
set search_path = public
set statement_timeout = '180s'
as $$
declare
  q text;
  inner_q text;
  ord text;
  part jsonb;
  has_id boolean;
  lim int := greatest(1, least(coalesce(p_limit, 400), 5000));
  off int := greatest(0, coalesce(p_offset, 0));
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
    inner_q := format('select * from public.%I where tenant_id = $1', p_table);
  elsif p_table = 'answers' then
    inner_q := 'select x.* from public.answers x '
               'join public.exam_attempts t on t.id = x.attempt_id where t.tenant_id = $1';
  elsif p_table = 'exam_questions' then
    inner_q := 'select x.* from public.exam_questions x '
               'join public.exams t on t.id = x.exam_id where t.tenant_id = $1';
  elsif p_table = 'question_options' then
    inner_q := 'select x.* from public.question_options x '
               'join public.questions t on t.id = x.question_id where t.tenant_id = $1';
  elsif p_table = 'course_sections' then
    inner_q := 'select x.* from public.course_sections x '
               'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'lessons' then
    inner_q := 'select x.* from public.lessons x '
               'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'course_translations' then
    inner_q := 'select x.* from public.course_translations x '
               'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'lesson_translations' then
    inner_q := 'select x.* from public.lesson_translations x '
               'join public.lessons l on l.id = x.lesson_id '
               'join public.courses t on t.id = l.course_id where t.tenant_id = $1';
  elsif p_table = 'lesson_progress' then
    inner_q := 'select x.* from public.lesson_progress x '
               'join public.lessons l on l.id = x.lesson_id '
               'join public.courses t on t.id = l.course_id where t.tenant_id = $1';
  elsif p_table = 'assignment_submissions' then
    inner_q := 'select x.* from public.assignment_submissions x '
               'join public.assignments t on t.id = x.assignment_id where t.tenant_id = $1';
  elsif p_table = 'support_messages' then
    inner_q := 'select x.* from public.support_messages x '
               'join public.support_tickets t on t.id = x.ticket_id where t.tenant_id = $1';
  elsif p_table = 'user_roles' then
    inner_q := 'select x.* from public.user_roles x '
               'join public.roles r on r.id = x.role_id where r.tenant_id = $1';
  elsif p_table = 'course_threads' then
    inner_q := 'select x.* from public.course_threads x '
               'join public.courses t on t.id = x.course_id where t.tenant_id = $1';
  elsif p_table = 'course_replies' then
    inner_q := 'select x.* from public.course_replies x '
               'join public.course_threads th on th.id = x.thread_id '
               'join public.courses t on t.id = th.course_id where t.tenant_id = $1';
  elsif p_table = 'live_attendance' then
    inner_q := 'select x.* from public.live_attendance x '
               'join public.live_sessions t on t.id = x.live_id where t.tenant_id = $1';
  else
    raise exception 'DEKI_WIPE:unknown_table:%', p_table;
  end if;

  -- Order by id when the table has one so pages never overlap; otherwise
  -- order by the row text, which is stable and unique for a given table.
  select exists (
    select 1 from information_schema.columns c
    where c.table_schema = 'public' and c.table_name = p_table and c.column_name = 'id'
  ) into has_id;
  ord := case when has_id then 'order by t.id' else 'order by to_jsonb(t)::text' end;

  -- The order and the page bounds belong INSIDE the subquery. Applied outside,
  -- they would sit next to an aggregate, and Postgres then asks for the whole
  -- row in a GROUP BY (error 42803), and LIMIT would bound the aggregate's one
  -- output row instead of the rows being read.
  q := format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) '
              'from (select * from (%s) t %s limit $2 offset $3) x', inner_q, ord);
  execute q into part using p_tenant, lim, off;
  return coalesce(part, '[]'::jsonb);
end;
$$;

revoke all on function public.tenant_export_table_page(uuid, text, int, int) from public, anon;
grant execute on function public.tenant_export_table_page(uuid, text, int, int) to authenticated;
