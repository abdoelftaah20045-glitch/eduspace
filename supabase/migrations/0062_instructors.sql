create table if not exists public.instructors (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null default public.default_tenant_id()
    references public.tenants (id) on delete cascade,
  name text not null,
  bio text,
  photo_url text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists instructors_tenant_name_uidx
  on public.instructors (tenant_id, lower(name));

alter table public.instructors enable row level security;

drop policy if exists instructors_read on public.instructors;
create policy instructors_read on public.instructors
  for select to authenticated
  using (public.is_tenant_member(tenant_id));

drop policy if exists instructors_admin_write on public.instructors;
create policy instructors_admin_write on public.instructors
  for all to authenticated
  using (public.is_tenant_admin(tenant_id))
  with check (public.is_tenant_admin(tenant_id));

alter table public.courses
  add column if not exists instructor_ref uuid
    references public.instructors (id) on delete set null;

insert into public.instructors (tenant_id, name, photo_url)
select distinct on (c.tenant_id, lower(trim(c.instructor_name)))
  c.tenant_id, trim(c.instructor_name), c.instructor_photo_url
from public.courses c
where coalesce(trim(c.instructor_name), '') <> ''
on conflict do nothing;

update public.courses c
set instructor_ref = i.id
from public.instructors i
where c.instructor_ref is null
  and i.tenant_id = c.tenant_id
  and lower(i.name) = lower(trim(c.instructor_name));
