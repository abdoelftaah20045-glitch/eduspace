-- part92: puts an export file back.
--
-- One function, no new tables, no data change until it is called. Run it on its
-- own; it depends on nothing newer than part81 (is_super_admin) and part84
-- (the export it reverses).
--
-- Why it exists: the danger zone could export and delete, and had no way back.
-- The export file is the backup, so this is the restore half of that pair.
--
-- How the app calls it: one call per table, in parent-before-child order, a few
-- hundred rows at a time, so no single request is big enough to hit a gateway
-- or statement limit. The app owns the order; this function owns the safety.
--
-- Safety rules baked in here, not only in the app:
--   * security definer, and raises unless public.is_super_admin().
--   * p_table must be one of a fixed list. A name outside it is refused, so the
--     function can never be pointed at profiles, tenants, auth or a system table.
--   * the tenant is always p_tenant, never a value taken from the file: when the
--     table has a tenant_id column, every row is forced to p_tenant.
--   * it never deletes or truncates anything. A partial import leaves the
--     database at least as full as it was.
--   * a row that already exists is updated in place when the table has a primary
--     key, so importing the same file twice changes nothing.
--   * one bad row is skipped and counted, never a reason to abort the import.
--     Rows are retried up to three times, because a child row can arrive before
--     its parent within the same chunk.
--   * ids are preserved exactly as they are in the file, so foreign keys and
--     storage paths still line up.
--
-- What it cannot bring back: a login. auth.users is not SQL, so a user whose
-- account was deleted needs the Admin API, and this function will skip their
-- rows and say so. Nothing else in the export depends on that.

create or replace function public.tenant_restore(
  p_tenant uuid,
  p_table text,
  p_rows jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  allowed constant text[] := array[
    'tenant_settings', 'tenant_memberships', 'user_roles', 'question_banks',
    'courses', 'course_sections', 'lessons', 'lesson_files',
    'lesson_translations', 'exams', 'questions', 'exam_questions',
    'question_options', 'exam_attempts', 'answers', 'favorites',
    'course_reviews', 'course_threads', 'course_replies', 'enrollments',
    'lesson_progress', 'assignments', 'assignment_submissions',
    'question_marks', 'announcements', 'notifications', 'library_folders',
    'library_items', 'live_sessions', 'live_attendance', 'support_tickets',
    'support_messages', 'coupons', 'subscription_plans', 'subscriptions',
    'payment_requests', 'invitations', 'certificates', 'course_staff'
  ];
  v_tbl regclass;
  v_has_tenant boolean;
  v_cols text[];
  v_col_list text;
  v_select_list text;
  v_conflict text;
  v_sql text;
  v_pk text[];
  v_rec jsonb;
  v_pending jsonb[];
  v_next jsonb[];
  v_pass int;
  v_restored int := 0;
  v_skipped int := 0;
  v_errors jsonb := '[]'::jsonb;
  v_msg text;
begin
  if not public.is_super_admin() then
    raise exception 'DEKI_RESTORE:not_super_admin'
      using errcode = 'insufficient_privilege';
  end if;
  if p_tenant is null then
    raise exception 'DEKI_RESTORE:no_tenant';
  end if;
  if p_table is null or p_table <> all(allowed) then
    raise exception 'DEKI_RESTORE:unknown_table:%', coalesce(p_table, '(null)');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'DEKI_RESTORE:rows_not_an_array';
  end if;
  if jsonb_array_length(p_rows) = 0 then
    return jsonb_build_object(
      'table', p_table, 'restored', 0, 'skipped', 0,
      'errors', '[]'::jsonb);
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    raise exception 'DEKI_RESTORE:chunk_too_big:%', jsonb_array_length(p_rows);
  end if;

  v_tbl := format('public.%I', p_table)::regclass;

  -- The columns this call carries: the ones the file has that the table still
  -- has. A column that was dropped is ignored; a column added since the export
  -- keeps its default instead of being forced to null.
  v_cols := array(
    select k
    from jsonb_object_keys(p_rows -> 0) as k
    where exists (
      select 1 from pg_attribute a
      where a.attrelid = v_tbl
        and a.attname = k
        and a.attnum > 0
        and not a.attisdropped
    )
    order by k
  );
  if v_cols is null or array_length(v_cols, 1) is null then
    raise exception 'DEKI_RESTORE:no_matching_columns:%', p_table;
  end if;

  select exists (
    select 1 from pg_attribute a
    where a.attrelid = v_tbl and a.attname = 'tenant_id'
      and a.attnum > 0 and not a.attisdropped
  ) into v_has_tenant;

  if v_has_tenant and not ('tenant_id' = any(v_cols)) then
    v_cols := v_cols || 'tenant_id'::text;
  end if;

  select string_agg(format('%I', c), ', ' order by c) into v_col_list
  from unnest(v_cols) as c;
  select string_agg(format('(r).%I', c), ', ' order by c) into v_select_list
  from unnest(v_cols) as c;

  -- Conflict target: the primary key, when the call carries all of it. Then a
  -- second import updates instead of duplicating. Without a usable key, a
  -- conflicting row is left alone rather than inserted twice.
  select array_agg(a.attname order by k.ord)
  into v_pk
  from pg_index i
  join unnest(i.indkey) with ordinality as k(attnum, ord) on true
  join pg_attribute a on a.attrelid = i.indrelid and a.attnum = k.attnum
  where i.indrelid = v_tbl and i.indisprimary;

  if v_pk is not null and v_pk <@ v_cols then
    declare
      v_keys text;
      v_sets text;
    begin
      select string_agg(format('%I', c), ', ') into v_keys
      from unnest(v_pk) as c;
      select string_agg(format('%I = excluded.%I', c, c), ', ') into v_sets
      from unnest(v_cols) as c
      where c <> all(v_pk);
      if v_sets is null then
        v_conflict := format('on conflict (%s) do nothing', v_keys);
      else
        v_conflict := format('on conflict (%s) do update set %s', v_keys, v_sets);
      end if;
    end;
  else
    v_conflict := 'on conflict do nothing';
  end if;

  v_sql := format(
    'insert into public.%1$I (%2$s) '
    'select %3$s from (select jsonb_populate_record(null::public.%1$I, $1) as r) s '
    '%4$s',
    p_table, v_col_list, v_select_list, v_conflict);

  v_pending := array(select value from jsonb_array_elements(p_rows));

  for v_pass in 1..3 loop
    exit when v_pending is null or array_length(v_pending, 1) is null;
    v_next := array[]::jsonb[];
    v_errors := '[]'::jsonb;
    foreach v_rec in array v_pending loop
      if v_has_tenant then
        v_rec := jsonb_set(v_rec, '{tenant_id}', to_jsonb(p_tenant::text), true);
      end if;
      begin
        execute v_sql using v_rec;
        v_restored := v_restored + 1;
      exception when others then
        v_msg := sqlerrm;
        v_next := v_next || v_rec;
        if jsonb_array_length(v_errors) < 10 then
          v_errors := v_errors || jsonb_build_object(
            'row', coalesce(v_rec ->> 'id', left(v_rec::text, 120)),
            'error', v_msg);
        end if;
      end;
    end loop;
    v_pending := v_next;
  end loop;

  if v_pending is not null and array_length(v_pending, 1) is not null then
    v_skipped := array_length(v_pending, 1);
  end if;

  return jsonb_build_object(
    'table', p_table,
    'restored', v_restored,
    'skipped', v_skipped,
    'errors', v_errors);
end;
$$;

revoke all on function public.tenant_restore(uuid, text, jsonb) from public, anon;
grant execute on function public.tenant_restore(uuid, text, jsonb) to authenticated;
