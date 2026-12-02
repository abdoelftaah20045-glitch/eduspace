-- part66: more indexes for the slow calls seen in the app (safe to run twice)
create index if not exists library_tenant_created_idx on public.library_items (tenant_id, created_at desc);
create index if not exists user_roles_user_idx on public.user_roles (user_id);
create index if not exists roles_tenant_idx on public.roles (tenant_id);
create index if not exists tenant_settings_tenant_key_idx on public.tenant_settings (tenant_id, setting_key);
create index if not exists lessons_course_only_idx on public.lessons (course_id);
create index if not exists courses_tenant_field_idx on public.courses (tenant_id, field);
analyze public.courses;
analyze public.library_items;
analyze public.lessons;
analyze public.enrollments;
