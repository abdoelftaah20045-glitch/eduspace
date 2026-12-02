-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 4 of 7
-- Closes: forged certificates. issue_certificate trusted lesson_progress and
-- exam_attempts, which students could write directly. Parts 2 and 3 lock
-- those tables; this part makes issue_certificate verify VIDEO lessons from
-- the raw watch data (lesson_watch.seen) instead of trusting the progress
-- row, so even progress rows forged before the hardening stop counting.
-- Non-video lessons are verified from lesson_progress (writable only through
-- complete_lesson or an admin since part 3).
-- Run AFTER parts 2 and 3. Safe to run more than once.
-- No app change needed.

-- Server-side truth: did this user really finish this lesson?
create or replace function public.lesson_completed_server(p_user uuid, p_lesson uuid)
returns boolean
language plpgsql stable security definer set search_path = public
as $$
declare
  l record;
  w record;
  d int;
  pct numeric;
  req int;
  watched int;
begin
  select ls.type, ls.duration_seconds, c.tenant_id into l
  from public.lessons ls
  join public.courses c on c.id = ls.course_id
  where ls.id = p_lesson;
  if not found then return false; end if;

  if l.type <> 'video' then
    -- non-video: completion row can only exist via complete_lesson/admin
    return exists (
      select 1 from public.lesson_progress lp
      where lp.user_id = p_user and lp.lesson_id = p_lesson and lp.completed
    );
  end if;

  -- video: recompute from the raw watched ranges, same percent rule as record_watch
  select * into w from public.lesson_watch
  where user_id = p_user and lesson_id = p_lesson;
  if not found then return false; end if;

  pct := least(greatest(coalesce(
    (select nullif(ts.setting_value ->> 'lesson_watch_percent', '')::numeric
     from public.tenant_settings ts
     where ts.tenant_id = l.tenant_id and ts.setting_key = 'ui_limits'),
    85), 50), 85);

  d := coalesce(nullif(l.duration_seconds, 0), nullif(w.duration, 0));
  if d is null then return false; end if;
  req := ceil(d * pct / 100.0);
  select coalesce(sum(upper(r) - lower(r)), 0) into watched from unnest(w.seen) r;
  return watched >= req;
end;
$$;
grant execute on function public.lesson_completed_server(uuid, uuid) to authenticated;

-- issue_certificate: same rules as before, but completion is verified
-- server-side lesson by lesson.
create or replace function public.issue_certificate(p_course uuid)
returns setof public.certificates
language plpgsql security definer set search_path = public
as $$
declare
  uid uuid := auth.uid();
  cs public.certificate_settings;
  c record;
  total int;
  done int;
  best numeric;
  nm text;
begin
  select * into c from public.certificates where user_id = uid and course_id = p_course;
  if found then return next c; return; end if;
  select * into cs from public.cert_effective_settings(p_course);
  if cs.id is not null and not cs.enabled then return; end if;
  if not exists (select 1 from public.enrollments e
                  where e.user_id = uid and e.course_id = p_course and e.status = 'active') then
    return;
  end if;

  select count(*) into total from public.lessons where course_id = p_course;
  select count(*) into done
  from public.lessons l
  where l.course_id = p_course
    and public.lesson_completed_server(uid, l.id);
  if total = 0 or done < total then return; end if;

  if coalesce(cs.min_exam_percent, 0) > 0 then
    select max(case when a.max_score > 0 then a.score / a.max_score * 100 else 0 end) into best
      from public.exam_attempts a join public.exams x on x.id = a.exam_id
     where a.user_id = uid and x.course_id = p_course
       and a.status in ('submitted','graded');
    if coalesce(best, 0) < cs.min_exam_percent then return; end if;
  end if;

  select coalesce(nullif(trim(full_name), ''), email) into nm from public.profiles where id = uid;
  return query
  insert into public.certificates
    (user_id, course_id, certificate_number, student_name, course_title, hours, tenant_id)
  select uid, p_course, public._cert_serial(), coalesce(nm, 'Student'), co.title, co.hours, co.tenant_id
    from public.courses co where co.id = p_course
  returning *;
end;
$$;
grant execute on function public.issue_certificate(uuid) to authenticated;

-- OPTIONAL cleanup (run manually if you want to wipe progress forged before
-- the hardening; legitimate video completions are recomputed from
-- lesson_watch so this only removes rows with no watch data behind them):
-- delete from public.lesson_progress lp
-- where lp.completed
--   and exists (select 1 from public.lessons l where l.id = lp.lesson_id and l.type = 'video')
--   and not exists (select 1 from public.lesson_watch w
--                   where w.user_id = lp.user_id and w.lesson_id = lp.lesson_id);

-- Check: both true after running.
select
  (select count(*) from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('lesson_completed_server', 'issue_certificate')) = 2 as functions_exist,
  true as ran;
