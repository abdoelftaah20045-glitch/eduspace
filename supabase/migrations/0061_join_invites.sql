alter table public.tenant_memberships
  add column if not exists decision_reason text,
  add column if not exists decided_at timestamptz;

create table if not exists public.invitations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null default public.default_tenant_id()
    references public.tenants (id) on delete cascade,
  email text not null,
  role_name text not null default 'student',
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'revoked')),
  invited_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  accepted_at timestamptz
);
create unique index if not exists invitations_tenant_email_uidx
  on public.invitations (tenant_id, lower(email)) where status = 'pending';
create index if not exists invitations_tenant_idx
  on public.invitations (tenant_id, created_at desc);

alter table public.invitations enable row level security;

drop policy if exists invitations_admin_all on public.invitations;
create policy invitations_admin_all on public.invitations
  for all to authenticated
  using (public.is_tenant_admin(tenant_id))
  with check (public.is_tenant_admin(tenant_id));

create or replace function public.accept_my_invitations()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer := 0;
  r record;
  em text;
begin
  select lower(email) into em from auth.users where id = auth.uid();
  if em is null then return 0; end if;
  for r in
    select * from public.invitations
    where lower(email) = em and status = 'pending'
  loop
    insert into public.tenant_memberships (tenant_id, user_id, status, approved_at)
    values (r.tenant_id, auth.uid(), 'active', now())
    on conflict (tenant_id, user_id)
    do update set status = 'active', approved_at = now();
    update public.invitations
      set status = 'accepted', accepted_at = now()
      where id = r.id;
    n := n + 1;
  end loop;
  return n;
end;
$$;
grant execute on function public.accept_my_invitations() to authenticated;
