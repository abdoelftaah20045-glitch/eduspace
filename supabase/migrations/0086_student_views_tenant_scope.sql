-- part87: a student reads exam questions from their own organization only.
-- Idempotent, replaces two views with the same columns in the same order.
-- Depends on part86 only in spirit; nothing here needs it to run first.
--
-- The gap: 0066 created student_questions and student_question_options so
-- students could take exams without seeing correct answers. Neither view had an
-- organization filter, and views run with their owner's rights, so a student in
-- one organization could read the question text of another organization's
-- published exams. Not the answers, but still another tenant's content.
--
-- The rule here, written the way the owner asked for it:
--   a student sees the questions of a published exam when
--     - they are an active member of that organization, or
--     - they are enrolled in a course of that organization (an admin can grant
--       an enrollment across organizations, and that student must still sit the
--       exam), or
--     - they have no active membership at all, which keeps the previous
--       behaviour for a brand new account whose membership is still pending.
--   Everyone else is blocked from other organizations' question text.
--
-- Options follow automatically: student_question_options joins
-- student_questions, so the same filter applies to it. Both are redefined here
-- so the file says what the database holds.

create or replace view public.student_questions as
select q.id, q.type, q.body, q.points, q.bank_id
from public.questions q
where exists (
  select 1
  from public.exam_questions eq
  join public.exams e on e.id = eq.exam_id
  where eq.question_id = q.id
    and e.status = 'published'
    and (
      public.is_tenant_member(e.tenant_id)
      or exists (
        select 1 from public.enrollments en
        where en.user_id = auth.uid() and en.tenant_id = e.tenant_id
      )
      or not exists (
        select 1 from public.tenant_memberships m
        where m.user_id = auth.uid() and m.status = 'active'
      )
    )
);

grant select on public.student_questions to authenticated;

create or replace view public.student_question_options as
select o.id, o.question_id, o.body, o.sort_order
from public.question_options o
join public.student_questions sq on sq.id = o.question_id
where sq.type <> 'fill_blank';

grant select on public.student_question_options to authenticated;
