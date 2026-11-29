-- Home banner / videos strip: videos from ALL published courses, for every
-- student (before this, lesson rows were only readable for enrolled courses
-- and free previews, so the strip only showed the student's own courses).
-- Returns only what the strip needs (title, video link, course) - random, a
-- few lessons per course, hidden lessons excluded. Safe to run anytime.
create or replace function public.home_video_pool(p_courses int default 120, p_per int default 3)
returns table (id uuid, title text, course_id uuid, media_url text, course_title text)
language sql stable security definer set search_path = public
as $$
  with picked as (
    select c.id, c.title
    from public.courses c
    where c.status = 'published'
      and exists (select 1 from public.lessons l
                  where l.course_id = c.id and coalesce(l.is_hidden, false) = false
                    and l.media_url ilike '%youtu%')
    order by random()
    limit greatest(1, least(p_courses, 300))
  ), ranked as (
    select l.id, l.title, l.course_id, l.media_url, p.title as course_title,
           row_number() over (partition by l.course_id order by random()) as rn
    from public.lessons l
    join picked p on p.id = l.course_id
    where coalesce(l.is_hidden, false) = false and l.media_url ilike '%youtu%'
  )
  select r.id, r.title, r.course_id, r.media_url, r.course_title
  from ranked r
  where r.rn <= greatest(1, least(p_per, 10))
  order by random();
$$;
grant execute on function public.home_video_pool(int, int) to authenticated;
