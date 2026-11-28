-- Deki: a student can remove a course from their own account.
-- Admins could already delete any enrollment (policy enrollments_write_admin).
drop policy if exists enrollments_delete_self on public.enrollments;
create policy enrollments_delete_self on public.enrollments
  for delete using (user_id = auth.uid());
