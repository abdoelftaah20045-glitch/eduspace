-- part86: the question bank is per organization, not platform-wide.
-- Idempotent, replaces two read policies. Depends on nothing new.
--
-- The bug: 0066 closed a real hole (students could read correct answers) by
-- making the raw questions and question_options tables admin-only. But it used
-- public.is_admin(), and that function asks "does this user hold a role named
-- admin or super_admin", with no tenant in it. Every organization gets its own
-- role named 'admin' (0019/0029), so after 0066 any organization's admin could
-- read every other organization's questions and options, including
-- question_options.is_correct. In a multi-tenant product that is a cross-tenant
-- leak, not just a permission style choice.
--
-- This replaces both policies with the tenant-scoped check the rest of the app
-- already uses. is_tenant_admin(t) is true for that organization's admins and
-- for a platform super admin, and false for everyone else, so:
--   * organization admins keep exactly the access they have today, inside their
--     own organization;
--   * a platform super admin keeps access to every organization;
--   * students are unaffected: they read the student_questions and
--     student_question_options views, which 0066 created for them and which
--     carry no is_correct and no explanation.

drop policy if exists questions_read_admin on public.questions;
create policy questions_read_admin on public.questions
  for select using (public.is_tenant_admin(tenant_id));

drop policy if exists question_options_read_admin on public.question_options;
create policy question_options_read_admin on public.question_options
  for select using (
    exists (
      select 1
      from public.questions q
      where q.id = question_options.question_id
        and public.is_tenant_admin(q.tenant_id)
    )
  );
