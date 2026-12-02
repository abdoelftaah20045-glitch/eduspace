create index if not exists courses_tenant_status_created_idx
  on public.courses (tenant_id, status, created_at desc);
create index if not exists enrollments_user_course_idx
  on public.enrollments (user_id, course_id);
create index if not exists lesson_progress_user_lesson_idx
  on public.lesson_progress (user_id, lesson_id);
create index if not exists favorites_user_tenant_idx
  on public.favorites (user_id, tenant_id);
create index if not exists course_reviews_course_rating_idx
  on public.course_reviews (course_id, rating);

create or replace view public.course_rating_stats
with (security_invoker = true) as
select course_id,
       count(*)::int as n,
       avg(rating)::float8 as avg_rating
from public.course_reviews
group by course_id;

grant select on public.course_rating_stats to authenticated;

analyze public.courses;
analyze public.enrollments;
analyze public.lesson_progress;
