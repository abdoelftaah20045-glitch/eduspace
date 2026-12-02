-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 1 of 7
-- Closes: students could read the correct answers (question_options.is_correct
-- and questions.explanation) for any published exam straight from the API.
-- What it does: two student-safe views without is_correct/explanation, and the
-- old student read policies on questions/question_options become admin-only.
-- Safe to run more than once.
-- App change needed (build agent): students fetch exam questions from
-- public.student_questions (id, type, body, points, bank_id) and
-- public.student_question_options (id, question_id, body, sort_order; no rows
-- for fill_blank questions - render the text input without options), not from
-- the raw tables. Admins keep using the raw tables.

-- Student-safe questions: only questions of published exams, no explanation.
-- bank_id included for the quiz/question-bank screens.
create or replace view public.student_questions as
select q.id, q.type, q.body, q.points, q.bank_id
from public.questions q
where exists (
  select 1
  from public.exam_questions eq
  join public.exams e on e.id = eq.exam_id
  where eq.question_id = q.id
    and e.status = 'published'
);

grant select on public.student_questions to authenticated;

-- Student-safe options: no is_correct, and NO rows at all for fill_blank
-- questions (their accepted answers are stored as option bodies with
-- is_correct = true, so the body itself would leak the answer).
create or replace view public.student_question_options as
select o.id, o.question_id, o.body, o.sort_order
from public.question_options o
join public.student_questions sq on sq.id = o.question_id
where sq.type <> 'fill_blank';

grant select on public.student_question_options to authenticated;

-- Raw tables become admin-only for reads (writes were already admin-only).
drop policy if exists questions_read on public.questions;
drop policy if exists questions_read_admin on public.questions;
create policy questions_read_admin on public.questions
  for select using (public.is_admin());

drop policy if exists question_options_read on public.question_options;
drop policy if exists question_options_read_admin on public.question_options;
create policy question_options_read_admin on public.question_options
  for select using (public.is_admin());

-- Check: these two must return true after running.
select
  (select count(*) from pg_policies
    where schemaname = 'public' and tablename = 'question_options'
      and policyname = 'question_options_read_admin') = 1 as options_admin_only,
  (select count(*) from pg_views
    where schemaname = 'public' and viewname = 'student_question_options') = 1 as safe_view_exists;
