-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 3 of 7
-- Closes: a student could mark any lesson completed by writing lesson_progress
-- directly, without watching anything.
-- What it does:
--   1. A trigger on lesson_progress: completed can only be set by
--      record_watch (video lessons), complete_lesson (non-video lessons),
--      or an admin. Any other write of completed = true fails with
--      error 'watch_required' (the app already understands this error).
--      Plain progress writes (last_viewed_at, position, watched_seconds)
--      keep working.
--   2. complete_lesson(lesson) -> jsonb : server-side completion for
--      NON-video lessons (text, pdf, document, presentation, audio, link,
--      live, quiz, assignment). Video lessons must go through record_watch.
-- Safe to run more than once.
-- App change needed (build agent): video lessons call record_watch only;
-- non-video lessons call complete_lesson instead of writing
-- lesson_progress.completed directly.

create or replace function public.complete_lesson(p_lesson uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  uid uuid := auth.uid();
  t text;
begin
  if uid is null then raise exception 'auth'; end if;
  select ls.type into t from public.lessons ls where ls.id = p_lesson;
  if t is null then raise exception 'not_found'; end if;
  if t = 'video' then
    raise exception 'watch_required';
  end if;
  perform set_config('deki.watch_ok', '1', true);
  insert into public.lesson_progress (user_id, lesson_id, completed, completed_at, last_viewed_at)
  values (uid, p_lesson, true, now(), now())
  on conflict (user_id, lesson_id) do update
    set completed = true,
        completed_at = coalesce(public.lesson_progress.completed_at, now()),
        last_viewed_at = now();
  return jsonb_build_object('done', true);
end;
$$;
grant execute on function public.complete_lesson(uuid) to authenticated;

create or replace function public.guard_lesson_progress_write()
returns trigger
language plpgsql
as $$
begin
  if public.is_admin() or public.is_super_admin() then
    return new;
  end if;
  if current_setting('deki.watch_ok', true) = '1' then
    return new;
  end if;
  if TG_OP = 'INSERT' then
    if new.completed is true then
      raise exception 'watch_required';
    end if;
    return new;
  end if;
  -- UPDATE: only block turning completed on; everything else stays allowed
  if new.completed is true and old.completed is not true then
    raise exception 'watch_required';
  end if;
  return new;
end;
$$;

drop trigger if exists lesson_progress_guard on public.lesson_progress;
create trigger lesson_progress_guard
  before insert or update on public.lesson_progress
  for each row execute function public.guard_lesson_progress_write();

-- Check: all true after running.
select
  (select count(*) from pg_trigger t
     join pg_class c on c.oid = t.tgrelid
     where c.relname = 'lesson_progress' and t.tgname = 'lesson_progress_guard') = 1 as guard_on,
  (select count(*) from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'complete_lesson') = 1 as rpc_exists;
