-- part52: removes duplicate COURSES (same title + teacher, or imported from the same playlist).
-- In each group it keeps ONE course: the one with student activity (enrollments, progress,
-- exam attempts, certificates, reviews, favorites, payments), else a published one, else the one
-- with the most lessons, else the oldest. The other copies are deleted with their lessons ONLY if
-- they have no student activity at all. A copy that has student activity is never deleted
-- (it is left in place and counted in the result). Safe to run more than once.
drop table if exists _act;
create temp table _act (course_id uuid primary key);

do $$
declare t text;
begin
  for t in select unnest(array['enrollments','certificates','course_reviews','favorites','payment_requests','course_threads'])
  loop
    if exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = t and column_name = 'course_id') then
      execute format('insert into _act select distinct course_id from public.%I where course_id is not null on conflict do nothing', t);
    end if;
  end loop;
  insert into _act select distinct l.course_id from public.lesson_progress lp
    join public.lessons l on l.id = lp.lesson_id on conflict do nothing;
  insert into _act select distinct e.course_id from public.exam_attempts a
    join public.exams e on e.id = a.exam_id where e.course_id is not null on conflict do nothing;
end $$;

drop table if exists _dc;
create temp table _dc as
select c.id, c.tenant_id,
       lower(btrim(c.title)) || '|' || lower(btrim(coalesce(c.instructor_name, ''))) as k_title,
       pl.pid as k_list,
       (a.course_id is not null) as active,
       (c.status = 'published') as pub,
       (select count(*) from public.lessons l where l.course_id = c.id) as nles,
       c.created_at
  from public.courses c
  left join _act a on a.course_id = c.id
  left join (
    select l.course_id, min(substring(l.media_url from 'list=([A-Za-z0-9_-]+)')) as pid
      from public.lessons l
     where l.media_url like '%list=%'
     group by l.course_id
    having count(distinct substring(l.media_url from 'list=([A-Za-z0-9_-]+)')) = 1
  ) pl on pl.course_id = c.id;

drop table if exists _res;
create temp table _res (kind text, n int);

do $$
declare
  g record;
  r record;
  pass int;
  gkey text;
  is_first boolean;
  removed int := 0;
  kept_active int := 0;
  groups int := 0;
begin
  for pass in 1..2 loop
    for g in
      select case when pass = 1 then tenant_id::text || '|' || k_title else tenant_id::text || '|' || k_list end as k
        from _dc
       where case when pass = 1 then k_title is not null else k_list is not null end
         and exists (select 1 from public.courses c where c.id = _dc.id)
       group by 1 having count(*) > 1
    loop
      groups := groups + 1;
      is_first := true;
      for r in
        select d.id, d.active from _dc d
         where exists (select 1 from public.courses c where c.id = d.id)
           and case when pass = 1 then d.tenant_id::text || '|' || d.k_title else d.tenant_id::text || '|' || coalesce(d.k_list, '') end = g.k
         order by d.active desc, d.pub desc, d.nles desc, d.created_at asc, d.id asc
      loop
        if is_first then
          is_first := false;
        elsif r.active then
          kept_active := kept_active + 1;
        else
          delete from public.courses where id = r.id;
          removed := removed + 1;
        end if;
      end loop;
    end loop;
  end loop;
  insert into _res values ('duplicate groups found', groups), ('duplicate courses deleted', removed),
                          ('duplicate copies kept because they have student activity', kept_active);
end $$;

select kind, n from _res;
