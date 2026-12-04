-- part73: library folders (spec S40 / A24). Idempotent. No dependency on other new files; run it whenever (numbering only).
-- This REPLACES part72_library_folders.sql. Do NOT run part72.
-- Tenant-safe: a folder can only have a parent in its own organization, and an
-- item can only be filed in a folder of its own organization (composite FKs).
-- Needs PostgreSQL 15+ (ON DELETE SET NULL (column list)); Supabase has it.
create table if not exists public.library_folders (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null default public.default_tenant_id() references public.tenants (id) on delete cascade,
  parent_id uuid,
  name text not null check (length(btrim(name)) > 0),
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'library_folders_id_tenant_key') then
    alter table public.library_folders add constraint library_folders_id_tenant_key unique (id, tenant_id);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'library_folders_parent_tenant_fk') then
    alter table public.library_folders add constraint library_folders_parent_tenant_fk
      foreign key (parent_id, tenant_id) references public.library_folders (id, tenant_id) on delete cascade;
  end if;
end $$;
alter table public.library_items add column if not exists folder_id uuid;
-- drop any single-column folder link (from an earlier draft) before adding the tenant-safe one
alter table public.library_items drop constraint if exists library_items_folder_id_fkey;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'library_items_folder_tenant_fk') then
    alter table public.library_items add constraint library_items_folder_tenant_fk
      foreign key (folder_id, tenant_id) references public.library_folders (id, tenant_id) on delete set null (folder_id);
  end if;
end $$;
create index if not exists library_folders_tenant_idx on public.library_folders (tenant_id, parent_id);
create index if not exists library_items_folder_idx on public.library_items (folder_id);
alter table public.library_folders enable row level security;
drop policy if exists library_folders_read on public.library_folders;
create policy library_folders_read on public.library_folders for select using (public.is_tenant_member(tenant_id));
drop policy if exists library_folders_admin on public.library_folders;
create policy library_folders_admin on public.library_folders for all using (public.is_tenant_admin(tenant_id)) with check (public.is_tenant_admin(tenant_id));
