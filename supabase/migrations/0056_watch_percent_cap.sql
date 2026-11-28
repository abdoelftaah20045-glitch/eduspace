-- Part 56: lesson completion needs at most 85% real watch time (the admin setting can lower it, never raise it above 85),
-- so a video that ends a bit early never leaves the student stuck at 88-90%. Replaces record_watch only (same as part53 otherwise).
-- Safe to run once or repeatedly. Replaces record_watch only.

create or replace function public.record_watch(p_lesson uuid, p_ranges text, p_duration int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid(); l record; cur record; pct numeric; d int; req int;
  inc int4multirange; fresh int4multirange; added int; el numeric; w int;
begin
  if uid is null then return null; end if;
  select ls.id, ls.type, ls.duration_seconds, c.tenant_id into l
    from public.lessons ls join public.courses c on c.id = ls.course_id where ls.id = p_lesson;
  if not found then return null; end if;
  if public.is_admin() then return jsonb_build_object('done', true, 'watched', 0, 'required', 0); end if;

  pct := least(greatest(coalesce((select nullif(ts.setting_value ->> 'lesson_watch_percent', '')::numeric
            from public.tenant_settings ts where ts.tenant_id = l.tenant_id and ts.setting_key = 'ui_limits'), 85), 50), 85);

  insert into public.lesson_watch (user_id, lesson_id) values (uid, p_lesson) on conflict do nothing;
  select * into cur from public.lesson_watch where user_id = uid and lesson_id = p_lesson for update;

  d := coalesce(nullif(l.duration_seconds, 0), nullif(cur.duration, 0),
                case when p_duration between 10 and 86400 then p_duration end);
  -- The stored lesson length can be longer than the real video, so the bar stops
  -- below 100%. When the player reports a length that is only up to 20% shorter,
  -- use the player's (still never less than 80% of the stored length).
  if l.duration_seconds is not null and l.duration_seconds > 0
     and p_duration between 10 and l.duration_seconds - 1
     and p_duration >= floor(l.duration_seconds * 0.8) then
    d := p_duration;
  end if;
  if d is null then return jsonb_build_object('done', false, 'watched', 0, 'required', 0, 'duration', 0); end if;
  if cur.duration is distinct from d then
    update public.lesson_watch set duration = d where user_id = uid and lesson_id = p_lesson;
  end if;

  begin
    inc := coalesce(nullif(p_ranges, ''), '{}')::int4multirange * int4multirange(int4range(0, d));
  exception when others then inc := '{}'::int4multirange;
  end;
  fresh := inc - cur.seen;
  select coalesce(sum(upper(r) - lower(r)), 0) into added from unnest(fresh) r;
  el := least(coalesce(extract(epoch from now() - cur.last_report), 0), 30);
  if added <= el * 2.6 + 12 then
    update public.lesson_watch set seen = cur.seen + fresh, last_report = now()
     where user_id = uid and lesson_id = p_lesson;
    cur.seen := cur.seen + fresh;
  else
    update public.lesson_watch set last_report = now() where user_id = uid and lesson_id = p_lesson;
  end if;

  select coalesce(sum(upper(r) - lower(r)), 0) into w from unnest(cur.seen) r;
  req := ceil(d * pct / 100.0);
  if w >= req then
    perform set_config('deki.watch_ok', '1', true);
    insert into public.lesson_progress (user_id, lesson_id, completed, completed_at, last_viewed_at)
      values (uid, p_lesson, true, now(), now())
      on conflict (user_id, lesson_id) do update
        set completed = true, completed_at = coalesce(public.lesson_progress.completed_at, now());
  end if;
  return jsonb_build_object('done', w >= req, 'watched', w, 'required', req, 'duration', d);
end $$;
grant execute on function public.record_watch(uuid, text, int) to authenticated;
