-- Recorded copy of the security SQL already run by the owner on the database. Do not re-run.
-- Deki security hardening - part 5 of 7
-- Closes: every private storage bucket (including other students' assignment
-- submissions and certificate files) was readable by ANY signed-in user.
-- What it does:
--   - submissions and certificates become per-user: you read only your own
--     folder; platform admins read everything; an org admin can read
--     submissions inside their org.
--   - resources and course-media stay readable by any signed-in user ON
--     PURPOSE: they hold the shared library books and lesson media that
--     every student must be able to open. Locking them per user would break
--     the app. Writes stay admin-only (unchanged).
--   - makes sure all private buckets are actually private (public = false).
-- Safe to run more than once.
-- No app change needed.

update storage.buckets set public = false
where id in ('resources', 'course-media', 'certificates', 'submissions', 'receipts', 'ticket-files')
  and public = true;

drop policy if exists private_files_read on storage.objects;

-- Shared learning content: any signed-in user reads (write is admin-only already).
drop policy if exists course_content_read on storage.objects;
create policy course_content_read on storage.objects
  for select to authenticated
  using (bucket_id in ('resources', 'course-media'));

-- Submissions: own folder, platform admins, or the org admin of that assignment.
-- Path shape: <user_id>/<assignment_id>/<filename>
drop policy if exists submissions_read on storage.objects;
create policy submissions_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'submissions'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_admin()
      or public.is_super_admin()
      or exists (
        select 1 from public.assignments a
        where a.id::text = (storage.foldername(name))[2]
          and public.is_tenant_admin(a.tenant_id)
      )
    )
  );

-- Certificates: own folder or platform admins.
-- Path shape: <user_id>/<filename>
drop policy if exists certificates_read on storage.objects;
create policy certificates_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'certificates'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_admin()
      or public.is_super_admin()
    )
  );

-- Check: all false (no private bucket left public).
select id, public
from storage.buckets
where id in ('resources', 'course-media', 'certificates', 'submissions', 'receipts', 'ticket-files')
order by id;
