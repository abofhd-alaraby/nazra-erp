-- 20261216146000  field permissions: a written reason for every opening
--
-- Decision (28 Dec 2026): a money field is closed by default, and opening one needs a recorded
-- decision — who, when, why. `who` and `when` already exist (audit_trail). This migration adds `why`.
--
-- THREE PARTS, one idea:
--   1. a small lookup of reasons, so the report can say "opened for 3 roles, all three: financial
--      review" instead of three free-text rows nobody reads;
--   2. a `reason` column on role_field_permissions, required whenever can_view is true — a row that
--      says "open" with no reason is a decision nobody can audit;
--   3. the writer takes the reason, validates it against the lookup, and refuses to open without one.
--
-- `preserved_default` is a code in the lookup and is marked is_decision = false: the backfill uses it
-- to record "this role kept the visibility it already had when the default changed". Keeping that
-- distinct from a real decision is what stops the report from claiming decisions nobody made.
--
-- ORDER: this replaces the 2-argument writer with a 3-argument one. The 2-argument call still works
-- (the reason defaults to null), but opening a field through it now fails with 22023 until the screen
-- sends a reason. That is the point: the screen ships with this, not after it.

-- 1) the reasons ---------------------------------------------------------------------------------

create table if not exists public.field_permission_reasons (
  code        text not null,
  label_ar    text not null,
  is_decision boolean not null default true,
  constraint field_permission_reasons_pkey primary key (code),
  constraint field_permission_reasons_label_not_blank check (btrim(label_ar) <> '')
);

comment on table public.field_permission_reasons is
  'Why a money field was opened. is_decision = false marks rows that record preserved state, not a decision.';
comment on column public.field_permission_reasons.is_decision is
  'false only for preserved_default: the role kept the visibility it already had. Not a decision by anyone.';

alter table public.field_permission_reasons enable row level security;

drop policy if exists field_permission_reasons_read on public.field_permission_reasons;
create policy field_permission_reasons_read on public.field_permission_reasons
  for select to authenticated using (true);

insert into public.field_permission_reasons (code, label_ar, is_decision) values
  ('preserved_default', 'محفوظ من الافتراضي القديم', false),
  ('financial_review',  'مراجعة مالية',              true),
  ('sales_work',        'عمل مبيعات',                true),
  ('collections',       'تحصيل ومتابعة أرصدة',       true),
  ('costing',           'تكلفة ومخزون',              true),
  ('payroll',           'رواتب',                     true),
  ('audit',             'تدقيق',                     true)
on conflict (code) do update set
  label_ar    = excluded.label_ar,
  is_decision = excluded.is_decision;

-- 2) the column ----------------------------------------------------------------------------------

alter table public.role_field_permissions
  add column if not exists reason text;

do $constraints$
begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.role_field_permissions'::regclass
                    and conname = 'role_field_permissions_reason_fk') then
    alter table public.role_field_permissions
      add constraint role_field_permissions_reason_fk
      foreign key (reason) references public.field_permission_reasons(code);
  end if;

  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.role_field_permissions'::regclass
                    and conname = 'role_field_permissions_reason_required') then
    alter table public.role_field_permissions
      add constraint role_field_permissions_reason_required
      check (can_view is not true or (reason is not null and btrim(reason) <> ''));
  end if;
end
$constraints$;

-- 3) the writer ----------------------------------------------------------------------------------

drop function if exists public.save_role_field_permissions(uuid, jsonb);

create or replace function public.save_role_field_permissions(
  _role_id uuid,
  _changes jsonb,
  _reason  text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_tenant uuid;
  v_role_tenant uuid;
  v_section text;
  v_fields jsonb;
  v_field text;
  v_flag jsonb;
  v_key text;
  v_open boolean;
  v_before jsonb;
  v_after jsonb;
  v_changed int := 0;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  select tenant_id into v_role_tenant from public.custom_roles where id = _role_id;
  if v_role_tenant is null or v_role_tenant <> v_tenant then
    raise exception 'ROLE_NOT_IN_TENANT';
  end if;

  if _changes is null or jsonb_typeof(_changes) <> 'object' then
    raise exception 'INVALID_CHANGES' using errcode = '22023';
  end if;

  -- A reason that is given must be one of the list, whether the call opens or closes.
  if _reason is not null and btrim(_reason) <> '' then
    if not exists (select 1 from public.field_permission_reasons r where r.code = _reason) then
      raise exception 'unknown reason %', _reason using errcode = '22023';
    end if;
  end if;

  select coalesce(jsonb_object_agg(section || '.' || field_name, can_view), '{}'::jsonb)
    into v_before
    from public.role_field_permissions
   where role_id = _role_id;

  for v_section, v_fields in select * from jsonb_each(_changes) loop
    if jsonb_typeof(v_fields) <> 'object' then
      raise exception 'INVALID_CHANGES' using errcode = '22023';
    end if;

    for v_field, v_flag in select * from jsonb_each(v_fields) loop
      v_key := v_section || '.' || v_field;

      if not exists (
        select 1 from public.field_catalog fc
         where fc.section = v_section
           and fc.field_name = v_field
           and fc.is_active
           and fc.reader = 'client'
      ) then
        raise exception 'unknown field %', v_key using errcode = '22023';
      end if;

      if jsonb_typeof(v_flag) <> 'boolean' then
        raise exception 'field % must be true or false', v_key using errcode = '22023';
      end if;

      v_open := (v_flag)::boolean;

      -- Opening needs a written reason. Closing does not.
      if v_open and (_reason is null or btrim(_reason) = '') then
        raise exception 'reason required to open %', v_key using errcode = '22023';
      end if;

      insert into public.role_field_permissions
        (role_id, section, field_name, tenant_id, can_view, can_edit, reason)
      values
        (_role_id, v_section, v_field, v_tenant, v_open, false,
         case when v_open then _reason else null end)
      on conflict (role_id, section, field_name) do update set
        tenant_id = v_tenant,
        can_view  = excluded.can_view,
        reason    = case when excluded.can_view then excluded.reason
                         else public.role_field_permissions.reason end;

      v_changed := v_changed + 1;
    end loop;
  end loop;

  select coalesce(jsonb_object_agg(section || '.' || field_name, can_view), '{}'::jsonb)
    into v_after
    from public.role_field_permissions
   where role_id = _role_id;

  insert into public.audit_trail
    (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
  values
    (v_tenant, auth.uid(), 'role_field_permissions', _role_id, 'UPDATE', v_before, v_after,
     array['can_view','reason']);

  return jsonb_build_object('changed', v_changed, 'reason', _reason,
                            'before', v_before, 'after', v_after);
end $function$;

revoke all on function public.save_role_field_permissions(uuid, jsonb, text) from public, anon;
grant execute on function public.save_role_field_permissions(uuid, jsonb, text) to authenticated;

comment on function public.save_role_field_permissions(uuid, jsonb, text) is
  'Writes the money field permissions a role may see. Admin only, same tenant, catalogue-validated fields, and a written reason to open one.';

-- 4) self-check -----------------------------------------------------------------------------------

do $chk$
declare
  v_src text;
  v_n int;
begin
  select prosrc into v_src from pg_proc
   where proname = 'save_role_field_permissions' and pronamespace = 'public'::regnamespace
     and pg_get_function_identity_arguments(oid) = '_role_id uuid, _changes jsonb, _reason text';
  if v_src is null then
    raise exception 'CHECK FAILED: the 3-argument writer is not the deployed one';
  end if;
  if position('reason required to open' in v_src) = 0 then
    raise exception 'CHECK FAILED: the open-without-reason guard is missing';
  end if;
  if to_regprocedure('public.save_role_field_permissions(uuid, jsonb)') is not null then
    raise exception 'CHECK FAILED: the old 2-argument writer still exists';
  end if;

  select count(*) into v_n from public.field_permission_reasons;
  if v_n <> 7 then
    raise exception 'CHECK FAILED: expected 7 reasons, found %', v_n;
  end if;

  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.role_field_permissions'::regclass
                    and conname = 'role_field_permissions_reason_required') then
    raise exception 'CHECK FAILED: the reason-on-open constraint is missing';
  end if;

  raise notice 'CHECK OK: reason column, 7 reasons, constraint, and the 3-argument writer are in place';
end
$chk$;
