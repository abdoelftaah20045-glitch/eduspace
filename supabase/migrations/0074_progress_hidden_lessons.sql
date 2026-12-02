-- Part 68: course progress can reach 100%.
--
-- Why: my_course_progress() (part 65) and the older course_progress_summary
-- view count every lesson of the course, including lessons hidden from
-- students (is_hidden = true: set by the admin, or automatically by the video
-- health check when a video is broken). A student can never complete a lesson
-- they are never shown, so the percent stopped around 88-90%.
--
-- What this does: same function name and the same output columns, so the app
-- needs nothing else. Hidden lessons are dropped from the total and from the
-- completed count. Safe to run more than once.
--
-- After running: open a course you finished, progress should now reach 100%.

create or replace function public.my_course_progress()
returns table (course_id uuid, total_lessons bigint, completed_lessons bigint, percent int)
language sql stable security definer set search_path = public
as $$
  select e.course_id,
         count(l.id) as total_lessons,
         count(lp.lesson_id) filter (where lp.completed) as completed_lessons,
         case when count(l.id) = 0 then 0
              else round(100.0 * count(lp.lesson_id) filter (where lp.completed) / count(l.id))::int
         end as percent
  from public.enrollments e
  left join public.lessons l
    on l.course_id = e.course_id
   and coalesce(l.is_hidden, false) = false
  left join public.lesson_progress lp
    on lp.lesson_id = l.id and lp.user_id = e.user_id
  where e.user_id = auth.uid() and e.status = 'active'
  group by e.course_id;
$$;

grant execute on function public.my_course_progress() to authenticated;

-- The old view is the fallback if the function is ever missing; keep both in
-- step so the two numbers never disagree.
create or replace view public.course_progress_summary
with (security_invoker = true) as
select
  e.user_id,
  e.course_id,
  count(l.id) as total_lessons,
  count(lp.lesson_id) filter (where lp.completed) as completed_lessons,
  case
    when count(l.id) = 0 then 0
    else round(100.0 * count(lp.lesson_id) filter (where lp.completed) / count(l.id))::int
  end as percent
from public.enrollments e
left join public.lessons l
  on l.course_id = e.course_id
 and coalesce(l.is_hidden, false) = false
left join public.lesson_progress lp
  on lp.lesson_id = l.id and lp.user_id = e.user_id
where e.status = 'active'
group by e.user_id, e.course_id;

-- Optional check after running: your own courses and their new percent.
select * from public.my_course_progress() order by percent desc;
