-- part51: optional source and license text per course.
-- Adds courses.source_note (text, empty by default). Safe to run more than once.
alter table public.courses
  add column if not exists source_note text;
