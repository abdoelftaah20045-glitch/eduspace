-- part79: signup can also store the student's stage (المرحلة). Idempotent, one statement.
-- Depends on: profiles.stage (exists since 0001) and the trigger from 0028. Nothing else.
-- Without it the app still works; the stage chosen at signup is simply not saved.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  insert into public.profiles (id, full_name, email, locale, phone, country,
                               governorate, institution, birth_date, stage)
  values (
    new.id,
    coalesce(m ->> 'full_name', ''),
    coalesce(new.email, ''),
    coalesce(m ->> 'locale', 'ar'),
    nullif(m ->> 'phone', ''),
    nullif(m ->> 'country', ''),
    nullif(m ->> 'governorate', ''),
    nullif(m ->> 'institution', ''),
    case when (m ->> 'birth_date') ~ '^\d{4}-\d{2}-\d{2}$'
         then (m ->> 'birth_date')::date else null end,
    nullif(left(m ->> 'stage', 80), '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;
