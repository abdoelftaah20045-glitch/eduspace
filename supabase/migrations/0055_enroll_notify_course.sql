-- Deki: the "course opened for you" notification now carries the course
-- id (tap opens that course) and its cover image.
create or replace function public.notify_on_enrollment()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  course_title text;
  course_cover text;
begin
  if new.source is distinct from 'manual' then
    return new;
  end if;
  if not coalesce(
    (select np.courses from public.notification_preferences np
     where np.user_id = new.user_id),
    true
  ) then
    return new;
  end if;
  select c.title, coalesce(nullif(c.cover_url, ''), nullif(c.instructor_photo_url, ''))
    into course_title, course_cover
  from public.courses c where c.id = new.course_id;
  insert into public.notifications (user_id, title, body, type, tenant_id, data)
  values (
    new.user_id,
    'اتفتح لك كورس جديد',
    'تم منحك الوصول لكورس "' || coalesce(course_title, '') || '"',
    'courses',
    new.tenant_id,
    jsonb_build_object(
      'course_id', new.course_id,
      'images', case when course_cover is null then '[]'::jsonb
                     else jsonb_build_array(course_cover) end
    )
  );
  return new;
end;
$$;
