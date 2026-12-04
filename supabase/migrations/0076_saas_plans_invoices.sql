-- part75: Super Admin platform plans + SaaS invoices (spec: "خطط المنصة", "فواتير المؤسسات").
-- Idempotent. OPTIONAL (spec says SaaS billing "if adopted"); nothing else needs it and it needs no other new file. Super admins only: no tenant admin or student can read or write these.
create table if not exists public.platform_plans (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) > 0),
  price numeric(10,2) not null default 0 check (price >= 0),
  currency text not null default 'EGP',
  billing_interval text not null default 'month' check (billing_interval in ('month','year')),
  max_students int check (max_students is null or max_students >= 0),
  max_staff int check (max_staff is null or max_staff >= 0),
  max_storage_gb int check (max_storage_gb is null or max_storage_gb >= 0),
  features text not null default '',
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.saas_invoices (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  plan_id uuid references public.platform_plans (id) on delete set null,
  amount numeric(10,2) not null check (amount >= 0),
  currency text not null default 'EGP',
  status text not null default 'unpaid' check (status in ('unpaid','paid','void')),
  period_start date,
  period_end date,
  note text,
  created_at timestamptz not null default now(),
  paid_at timestamptz
);
create index if not exists saas_invoices_tenant_idx on public.saas_invoices (tenant_id, created_at desc);
alter table public.platform_plans enable row level security;
alter table public.saas_invoices enable row level security;
drop policy if exists platform_plans_super on public.platform_plans;
create policy platform_plans_super on public.platform_plans for all using (public.is_super_admin()) with check (public.is_super_admin());
drop policy if exists saas_invoices_super on public.saas_invoices;
create policy saas_invoices_super on public.saas_invoices for all using (public.is_super_admin()) with check (public.is_super_admin());
