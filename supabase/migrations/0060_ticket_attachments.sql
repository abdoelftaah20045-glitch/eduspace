alter table public.support_messages
  add column if not exists attachment_path text,
  add column if not exists attachment_name text;

insert into storage.buckets (id, name, public, file_size_limit)
values ('ticket-files', 'ticket-files', false, 5242880)
on conflict (id) do update set file_size_limit = 5242880;

drop policy if exists ticket_files_insert on storage.objects;
create policy ticket_files_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'ticket-files'
    and exists (
      select 1 from public.support_tickets t
      where t.id::text = (storage.foldername(name))[1]
        and (
          public.is_tenant_admin(t.tenant_id)
          or (t.user_id = auth.uid() and public.is_tenant_member(t.tenant_id))
        )
    )
  );

drop policy if exists ticket_files_select on storage.objects;
create policy ticket_files_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'ticket-files'
    and exists (
      select 1 from public.support_tickets t
      where t.id::text = (storage.foldername(name))[1]
        and (
          public.is_tenant_admin(t.tenant_id)
          or (t.user_id = auth.uid() and public.is_tenant_member(t.tenant_id))
        )
    )
  );
