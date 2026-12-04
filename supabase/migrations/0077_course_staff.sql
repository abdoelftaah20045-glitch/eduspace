-- part76: course_staff (RBAC step 1). Idempotent. Depends on nothing new (not on part75); the number is only an order of writing.
-- Adds a table, a helper and a backfill. It changes NO existing policy, so nothing in the app changes.
-- A user listed here can later be allowed to manage only that course (step 2, separate file).
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'courses_id_tenant_key') then
    alter table public.courses add constraint courses_id_tenant_key unique (id, tenant_id);
  end if;
end $$;

create table if not exists public.course_staff (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete cascade,
  course_id uuid not null,
  user_id uuid not null,
  role text not null default 'instructor' check (role in ('instructor', 'assistant')),
  created_at timestamptz not null default now(),
  unique (course_id, user_id),
  constraint course_staff_course_tenant_fk foreign key (course_id, tenant_id)
    references public.courses (id, tenant_id) on delete cascade,
  constraint course_staff_member_tenant_fk foreign key (tenant_id, user_id)
    references public.tenant_memberships (tenant_id, user_id) on delete cascade
);
create index if not exists course_staff_user_idx on public.course_staff (user_id, tenant_id);
alter table public.course_staff enable row level security;
drop policy if exists course_staff_read on public.course_staff;
create policy course_staff_read on public.course_staff for select
  using (public.is_tenant_admin(tenant_id) or user_id = auth.uid());
drop policy if exists course_staff_admin on public.course_staff;
create policy course_staff_admin on public.course_staff for all
  using (public.is_tenant_admin(tenant_id)) with check (public.is_tenant_admin(tenant_id));

-- True for tenant admins (they keep full control) and for staff listed on that course.
create or replace function public.can_manage_course(c uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.courses co
    where co.id = c
      and (
        public.is_tenant_admin(co.tenant_id)
        or exists (select 1 from public.course_staff cs
                   where cs.course_id = co.id and cs.user_id = auth.uid())
      )
  )
$$;
revoke all on function public.can_manage_course(uuid) from public, anon;
grant execute on function public.can_manage_course(uuid) to authenticated;

-- Backfill: each course's current instructor (courses.instructor_id) who is a member of the same organization.
insert into public.course_staff (tenant_id, course_id, user_id, role)
select c.tenant_id, c.id, c.instructor_id, 'instructor'
from public.courses c
join public.tenant_memberships m on m.tenant_id = c.tenant_id and m.user_id = c.instructor_id
where c.instructor_id is not null
on conflict (course_id, user_id) do nothing;

-- Proof: read this result. no_instructor and not_a_member are courses that need a decision.
select
  (select count(*) from public.courses) as courses_total,
  (select count(*) from public.course_staff where role = 'instructor') as course_staff_rows,
  (select count(*) from public.courses where instructor_id is null) as no_instructor,
  (select count(*) from public.courses c where c.instructor_id is not null
     and not exists (select 1 from public.tenant_memberships m
                     where m.tenant_id = c.tenant_id and m.user_id = c.instructor_id)) as not_a_member;
