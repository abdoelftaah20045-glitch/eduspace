-- part67: server-side shortcuts for the slowest calls. Safe to run twice.
-- The app uses each function when it exists and falls back to the old query when it does not.

-- 1) Category list for the chips and Discover tiles: one row per category
--    (replaces downloading field/cover/status of every course).
create or replace function public.course_facets(p_tenant uuid)
returns table (field text, n bigint, cover_url text, status text)
language sql stable security invoker set search_path = public
as $$
  select btrim(c.field) as field,
         count(*) as n,
         (array_agg(c.cover_url order by
            (case
               when lower(c.cover_url) like '%/default.%' or lower(c.cover_url) like '%mqdefault%' or lower(c.cover_url) like '%sddefault%' then 0
               when lower(c.cover_url) like '%maxresdefault%' or lower(c.cover_url) like '%hq720%' or lower(c.cover_url) not like '%ytimg.com%' then 3
               else 1 end
             + (case when c.status = 'published' then 1 else 0 end)) desc)
            filter (where c.cover_url like 'http%'))[1] as cover_url,
         'published'::text as status
  from public.courses c
  where c.tenant_id = p_tenant
    and c.status in ('published', 'draft')
    and coalesce(btrim(c.field), '') <> ''
  group by btrim(c.field);
$$;
grant execute on function public.course_facets(uuid) to authenticated;

-- 2) My progress per course without the heavy view (the view re-checks the
--    lessons policy row by row). Only the caller's own rows.
create or replace function public.my_course_progress()
returns table (course_id uuid, total_lessons bigint, completed_lessons bigint, percent int)
language sql stable security definer set search_path = public
as $$
  select e.course_id,
         count(l.id),
         count(lp.lesson_id) filter (where lp.completed),
         case when count(l.id) = 0 then 0
              else round(100.0 * count(lp.lesson_id) filter (where lp.completed) / count(l.id))::int end
  from public.enrollments e
  left join public.lessons l on l.course_id = e.course_id
  left join public.lesson_progress lp on lp.lesson_id = l.id and lp.user_id = e.user_id
  where e.user_id = auth.uid() and e.status = 'active'
  group by e.course_id;
$$;
grant execute on function public.my_course_progress() to authenticated;

-- 3) Home video pool: lets the lookup find YouTube lessons by index.
create index if not exists lessons_yt_pool_idx on public.lessons (course_id)
  where coalesce(is_hidden, false) = false and media_url ilike '%youtu%';
analyze public.lessons;
