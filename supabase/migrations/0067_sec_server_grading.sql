-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 2 of 7
-- Closes: a student could write their own exam score/passed directly into
-- exam_attempts (and insert an already-"submitted" attempt with full marks).
-- What it does:
--   1. start_exam_attempt(exam) -> uuid : server-side attempt start, enforces
--      published + availability window + max_attempts. Direct inserts are no
--      longer allowed for students.
--   2. submit_exam_attempt(attempt, answers jsonb) -> jsonb : server-side
--      grading (mcq/true_false/multi/fill_blank auto, essay left for admin),
--      writes answers + score/passed/status. Enforces the exam time limit
--      (rejects submissions later than duration_minutes + 5 minutes grace with
--      error 'time_expired').
--   3. get_attempt_review(attempt) -> jsonb : questions WITH correct answers,
--      explanations and the student's answers, only after submit, only for
--      the attempt owner or an admin.
--   4. Triggers that block any direct student write of grading columns on
--      exam_attempts, and any direct student write on answers.
-- Safe to run more than once.
-- App change needed (build agent): stop writing exam_attempts/answers from the
-- client; call start_exam_attempt / submit_exam_attempt / get_attempt_review.

-- ---------- 1. start an attempt ----------
create or replace function public.start_exam_attempt(p_exam uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  uid uuid := auth.uid();
  e record;
  n int;
  pid uuid;
begin
  if uid is null then raise exception 'auth'; end if;
  select * into e from public.exams where id = p_exam;
  if e.id is null or e.status <> 'published' then
    raise exception 'exam_not_available';
  end if;
  if e.available_from is not null and now() < e.available_from then
    raise exception 'exam_not_available';
  end if;
  if e.available_until is not null and now() > e.available_until then
    raise exception 'exam_closed';
  end if;
  -- finished attempts count toward max_attempts (max_attempts <= 0 = unlimited)
  select count(*) into n from public.exam_attempts
   where exam_id = p_exam and user_id = uid and status <> 'in_progress';
  if coalesce(e.max_attempts, 0) > 0 and n >= e.max_attempts then
    raise exception 'no_attempts_left';
  end if;
  -- reuse an open attempt instead of stacking new ones
  select id into pid from public.exam_attempts
   where exam_id = p_exam and user_id = uid and status = 'in_progress'
   order by started_at desc limit 1;
  if pid is not null then return pid; end if;
  perform set_config('deki.grade_ok', '1', true);
  insert into public.exam_attempts (exam_id, user_id, tenant_id, status)
  values (p_exam, uid, e.tenant_id, 'in_progress')
  returning id into pid;
  return pid;
end;
$$;
grant execute on function public.start_exam_attempt(uuid) to authenticated;

-- ---------- 2. submit + grade on the server ----------
-- p_answers shape: [{"question_id": "<uuid>", "selected_option_ids": ["<uuid>", ...], "text_answer": "..."}]
create or replace function public.submit_exam_attempt(p_attempt uuid, p_answers jsonb default '[]'::jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  uid uuid := auth.uid();
  a record;
  e record;
  q record;
  ans jsonb;
  chosen uuid[];
  right_ids uuid[];
  given text;
  accepted text[];
  correct boolean;
  awarded numeric;
  score numeric := 0;
  mx numeric := 0;
  results jsonb := '[]'::jsonb;
begin
  if uid is null then raise exception 'auth'; end if;
  select * into a from public.exam_attempts where id = p_attempt;
  if a.id is null or a.user_id <> uid then raise exception 'not_found'; end if;
  if a.status <> 'in_progress' then raise exception 'already_submitted'; end if;
  select * into e from public.exams where id = a.exam_id;
  if e.duration_minutes is not null
     and now() > a.started_at + make_interval(mins => e.duration_minutes) + interval '5 minutes' then
    raise exception 'time_expired';
  end if;

  perform set_config('deki.grade_ok', '1', true);

  for q in
    select qu.id, qu.type, qu.points
    from public.questions qu
    join public.exam_questions eq on eq.question_id = qu.id
    where eq.exam_id = a.exam_id
    order by eq.sort_order
  loop
    mx := mx + q.points;
    ans := (
      select v from jsonb_array_elements(coalesce(p_answers, '[]'::jsonb)) v
      where v->>'question_id' = q.id::text
      limit 1
    );
    chosen := null;
    if ans is not null and jsonb_typeof(ans->'selected_option_ids') = 'array' then
      select coalesce(array_agg(x::uuid), '{}') into chosen
      from jsonb_array_elements_text(ans->'selected_option_ids') x;
    end if;
    select coalesce(array_agg(o.id), '{}') into right_ids
    from public.question_options o
    where o.question_id = q.id and o.is_correct;

    correct := null;
    awarded := 0;
    if q.type in ('mcq', 'true_false') then
      correct := chosen is not null
                 and array_length(chosen, 1) = 1
                and array_length(right_ids, 1) >= 1
                 and chosen[1] = right_ids[1];
    elsif q.type = 'multi' then
      correct := chosen is not null
                 and coalesce(array_length(chosen, 1), 0) > 0
                 and chosen @> right_ids
                 and right_ids @> chosen;
    elsif q.type = 'fill_blank' then
      given := lower(trim(coalesce(ans->>'text_answer', '')));
      select coalesce(array_agg(lower(trim(o.body))), '{}') into accepted
      from public.question_options o
      where o.question_id = q.id and o.is_correct;
      correct := given <> '' and given = any(accepted);
    end if;
    -- essay stays correct = null, awarded = 0 until an admin grades it
    if correct then
      awarded := q.points;
      score := score + awarded;
    end if;

    insert into public.answers
      (attempt_id, question_id, selected_option_ids, text_answer, is_correct, points_awarded)
    values
      (p_attempt, q.id, chosen,
       case when ans is not null then ans->>'text_answer' end,
       correct, awarded)
    on conflict (attempt_id, question_id) do update
      set selected_option_ids = excluded.selected_option_ids,
          text_answer = excluded.text_answer,
          is_correct = excluded.is_correct,
          points_awarded = excluded.points_awarded;

    results := results || jsonb_build_object(
      'question_id', q.id,
      'is_correct', correct,
      'points_awarded', awarded
    );
  end loop;

  update public.exam_attempts
     set status = 'submitted',
         score = score,
         max_score = mx,
         passed = score >= coalesce(e.pass_grade, 0),
         submitted_at = now()
   where id = p_attempt;

  return jsonb_build_object(
    'attempt_id', p_attempt,
    'score', score,
    'max_score', mx,
    'passed', score >= coalesce(e.pass_grade, 0),
    'results', results
  );
end;
$$;
grant execute on function public.submit_exam_attempt(uuid, jsonb) to authenticated;

-- ---------- 3. review after submit ----------
create or replace function public.get_attempt_review(p_attempt uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  uid uuid := auth.uid();
  a record;
  out jsonb;
begin
  if uid is null then raise exception 'auth'; end if;
  select * into a from public.exam_attempts where id = p_attempt;
  if a.id is null then raise exception 'not_found'; end if;
  if a.user_id <> uid
     and not public.is_admin()
     and not public.is_tenant_admin(a.tenant_id) then
    raise exception 'not_allowed';
  end if;
  if a.status = 'in_progress' then raise exception 'not_submitted'; end if;

  select jsonb_build_object(
    'attempt', jsonb_build_object(
      'id', a.id, 'status', a.status, 'score', a.score,
      'max_score', a.max_score, 'passed', a.passed,
      'started_at', a.started_at, 'submitted_at', a.submitted_at
    ),
    'questions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', qu.id, 'type', qu.type, 'body', qu.body, 'points', qu.points,
        'explanation', qu.explanation,
        'sort_order', eq.sort_order,
        'options', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', o.id, 'body', o.body, 'sort_order', o.sort_order,
            'is_correct', o.is_correct
          ) order by o.sort_order)
          from public.question_options o where o.question_id = qu.id
        ), '[]'::jsonb),
        'my_answer', (
          select jsonb_build_object(
            'selected_option_ids', an.selected_option_ids,
            'text_answer', an.text_answer,
            'is_correct', an.is_correct,
            'points_awarded', an.points_awarded
          )
          from public.answers an
          where an.attempt_id = a.id and an.question_id = qu.id
        )
      ) order by eq.sort_order)
      from public.exam_questions eq
      join public.questions qu on qu.id = eq.question_id
      where eq.exam_id = a.exam_id
    ), '[]'::jsonb)
  ) into out;
  return out;
end;
$$;
grant execute on function public.get_attempt_review(uuid) to authenticated;

-- ---------- 4. lock direct writes ----------
create or replace function public.guard_exam_attempt_write()
returns trigger
language plpgsql
as $$
begin
  if public.is_admin() or public.is_super_admin() then
    return new;
  end if;
  if TG_OP = 'UPDATE' and public.is_tenant_admin(old.tenant_id) then
    return new;
  end if;
  if current_setting('deki.grade_ok', true) = '1' then
    return new;
  end if;
  if TG_OP = 'INSERT' then
    -- anything a student inserts becomes a clean in-progress attempt
    new.status := 'in_progress';
    new.score := null;
    new.max_score := null;
    new.passed := null;
    new.submitted_at := null;
    return new;
  end if;
  if new.status is distinct from old.status
     or new.score is distinct from old.score
     or new.max_score is distinct from old.max_score
     or new.passed is distinct from old.passed
     or new.submitted_at is distinct from old.submitted_at
     or new.started_at is distinct from old.started_at
     or new.exam_id is distinct from old.exam_id
     or new.user_id is distinct from old.user_id
     or new.tenant_id is distinct from old.tenant_id then
    raise exception 'server_grades_only';
  end if;
  return new;
end;
$$;

drop trigger if exists exam_attempts_guard on public.exam_attempts;
create trigger exam_attempts_guard
  before insert or update on public.exam_attempts
  for each row execute function public.guard_exam_attempt_write();

create or replace function public.guard_answer_write()
returns trigger
language plpgsql
as $$
declare
  t_id uuid;
begin
  if public.is_admin() or public.is_super_admin() then
    return new;
  end if;
  select a.tenant_id into t_id
  from public.exam_attempts a
  where a.id = coalesce(new.attempt_id, old.attempt_id);
  if t_id is not null and public.is_tenant_admin(t_id) then
    return new;
  end if;
  if current_setting('deki.grade_ok', true) = '1' then
    return new;
  end if;
  raise exception 'server_grades_only';
end;
$$;

drop trigger if exists answers_guard on public.answers;
create trigger answers_guard
  before insert or update on public.answers
  for each row execute function public.guard_answer_write();

-- Students no longer insert or update attempts/answers directly.
drop policy if exists attempts_insert on public.exam_attempts;
drop policy if exists attempts_update on public.exam_attempts;
drop policy if exists attempts_update_admin on public.exam_attempts;
create policy attempts_update_admin on public.exam_attempts
  for update using (public.is_admin() or public.is_tenant_admin(tenant_id));

drop policy if exists answers_insert on public.answers;
drop policy if exists answers_update on public.answers;
drop policy if exists answers_write_admin on public.answers;
create policy answers_write_admin on public.answers
  for all
  using (
    public.is_admin()
    or exists (
      select 1 from public.exam_attempts a
      where a.id = answers.attempt_id
        and public.is_tenant_admin(a.tenant_id)
    )
  )
  with check (
    public.is_admin()
    or exists (
      select 1 from public.exam_attempts a
      where a.id = answers.attempt_id
        and public.is_tenant_admin(a.tenant_id)
    )
  );

-- Check: all true after running.
select
  (select count(*) from pg_trigger t
     join pg_class c on c.oid = t.tgrelid
     where c.relname = 'exam_attempts' and t.tgname = 'exam_attempts_guard') = 1 as attempts_guard_on,
  (select count(*) from pg_trigger t
     join pg_class c on c.oid = t.tgrelid
     where c.relname = 'answers' and t.tgname = 'answers_guard') = 1 as answers_guard_on,
  (select count(*) from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('start_exam_attempt', 'submit_exam_attempt', 'get_attempt_review')) = 3 as rpcs_exist;
