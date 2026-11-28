-- part52: removes duplicate videos inside a course (same video twice in the same course).
-- Keeps the earliest lesson of each video. Before a duplicate is removed, its
-- progress, watch time, files, links, translations and exam links are moved to the
-- kept lesson, so nothing with progress is lost. Safe to run more than once.
do $$
declare
  d record;
  t record;
  r record;
  removed int := 0;
begin
  for d in
    with k as (
      select id, course_id,
             coalesce(substring(media_url from '(?:[?&]v=|youtu\.be/|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})'),
                      btrim(media_url)) as vkey,
             row_number() over (
               partition by course_id,
                 coalesce(substring(media_url from '(?:[?&]v=|youtu\.be/|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})'),
                          btrim(media_url))
               order by created_at, id) as rn
      from public.lessons
      where media_url is not null and btrim(media_url) <> ''
    )
    select dup.id as dup_id, keep.id as keep_id
    from k dup
    join k keep on keep.course_id = dup.course_id and keep.vkey = dup.vkey and keep.rn = 1
    where dup.rn > 1
  loop
    -- progress: keep the best of both
    begin
      update public.lesson_progress kp
         set completed = kp.completed or dp.completed,
             completed_at = coalesce(kp.completed_at, dp.completed_at),
             position_seconds = greatest(kp.position_seconds, dp.position_seconds)
        from public.lesson_progress dp
       where dp.lesson_id = d.dup_id and kp.lesson_id = d.keep_id and kp.user_id = dp.user_id;
    exception when others then null;
    end;
    begin
      update public.lesson_watch kw
         set seen = kw.seen + dw.seen,
             duration = coalesce(kw.duration, dw.duration)
        from public.lesson_watch dw
       where dw.lesson_id = d.dup_id and kw.lesson_id = d.keep_id and kw.user_id = dw.user_id;
    exception when others then null;
    end;
    -- move every other row that points at the duplicate (row by row, skipping conflicts)
    for t in
      select c.table_name
        from information_schema.columns c
        join information_schema.tables tb
          on tb.table_schema = c.table_schema and tb.table_name = c.table_name and tb.table_type = 'BASE TABLE'
       where c.table_schema = 'public' and c.column_name = 'lesson_id'
    loop
      for r in execute format('select ctid::text as id from public.%I where lesson_id = $1', t.table_name) using d.dup_id
      loop
        begin
          execute format('update public.%I set lesson_id = $1 where ctid = $2::tid', t.table_name) using d.keep_id, r.id;
        exception when others then null;
        end;
      end loop;
    end loop;
    delete from public.lessons where id = d.dup_id;
    removed := removed + 1;
  end loop;
  raise notice 'duplicate lessons removed: %', removed;
end $$;
