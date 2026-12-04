-- part72: library folders (spec S40 / A24). Idempotent. Run AFTER part71.
-- One folders table per organization, items point at a folder (null = top level).
create table if not exists public.library_folders (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null default public.default_tenant_id() references public.tenants (id) on delete cascade,
  parent_id uuid references public.library_folders (id) on delete cascade,
  name text not null check (length(btrim(name)) > 0),
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists library_folders_tenant_idx on public.library_folders (tenant_id, parent_id);
alter table public.library_items add column if not exists folder_id uuid references public.library_folders (id) on delete set null;
create index if not exists library_items_folder_idx on public.library_items (folder_id);
alter table public.library_folders enable row level security;
drop policy if exists library_folders_read on public.library_folders;
create policy library_folders_read on public.library_folders for select using (public.is_tenant_member(tenant_id));
drop policy if exists library_folders_admin on public.library_folders;
create policy library_folders_admin on public.library_folders for all using (public.is_tenant_admin(tenant_id)) with check (public.is_tenant_admin(tenant_id));
