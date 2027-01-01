-- 20261216148000  backfill: every existing role gets an explicit row for every active money field
--
-- ⚠ THIS IS NOT AN IMPROVEMENT — IT IS A PRECONDITION FOR THE GATE.
-- private.can_view_money (20261210610000) denies when no allow row exists: its step 6 requires an
-- explicit allow row on the section's fields. The client treats absence as visible. Run the gate
-- before this migration and the four roles with no rows are denied in the database while still shown
-- money on screen — half-working screens and errors, which is worse than either state alone. After
-- this migration no role has a missing row, so absence stops being a state that exists.
--
-- WHY THIS EXISTS
-- The reader treats a missing row as visible: `canViewField` returns `permission?.can_view ?? true`.
-- Measured on the published database (16 Dec 2026): role_field_permissions holds 10 rows across TWO
-- roles (أمين مخزن · مشاهد). The other FOUR custom roles — مدير النظام · موظف مبيعات · محاسب ·
-- موارد بشرية — have no rows at all, which means they see every money field today, silently, because
-- absence reads as visible.
--
-- So the ten rows are consistent with the decision "hidden by default" but they cover two roles out of
-- six. The four remaining roles are visible for one reason only: nobody ever wrote a row for them.
--
-- WHAT THIS DOES — AND WHAT IT DOES NOT
-- Decision (28 Dec 2026): existing roles keep the visibility they already have; only NEW roles start
-- closed. So this writes `can_view = true` with `reason = 'preserved_default'` for the missing pairs —
-- it records today's effective state instead of changing it. Nothing opens that was closed, and nobody
-- who could see money loses it on this migration.
--
-- New roles are closed by the trigger in 20261216147000, not here.
--
-- WHY IT MUST RUN BEFORE THE DEFAULT FLIP
-- The UI change (`?? true` → `?? false`) makes absence mean closed. Run that first and the four roles
-- with no rows lose money in the middle of a working day, with no row to explain why. Run this first
-- and the flip changes nothing for anybody: every role already carries an explicit answer.
--
-- ONLY CLIENT FIELDS. The backfill preserves visibility for the fields the app reads (`reader =
-- 'client'`). A field read by the money gate is not preserved-visible: granting it here would open the
-- server side for every role, which is the opposite of the decision. Gate fields are seeded by the
-- money-gate package, per role, deliberately.
--
-- Invariant this migration establishes: for every custom role and every active catalogue field there is
-- exactly one row. After it, absence is not a state that exists for any existing role.
--
-- `preserved_default` is is_decision = false in field_permission_reasons: it records preserved state,
-- not a decision by anyone. A report that counts decisions must not count these.

do $backfill$
declare
  v_inserted int;
  v_active int;
  v_roles int;
  v_total int;
begin
  select count(*) into v_active from public.field_catalog where is_active and reader = 'client';
  select count(*) into v_roles  from public.custom_roles;

  if v_active = 0 then
    raise exception 'ABORTED: field_catalog has no active field. Nothing to backfill against.';
  end if;

  insert into public.role_field_permissions
    (role_id, section, field_name, tenant_id, can_view, can_edit, reason)
  select cr.id, fc.section, fc.field_name, cr.tenant_id, true, false, 'preserved_default'
    from public.custom_roles cr
    cross join public.field_catalog fc
   where fc.is_active
     and fc.reader = 'client'
     and not exists (
       select 1 from public.role_field_permissions p
        where p.role_id = cr.id
          and p.section = fc.section
          and p.field_name = fc.field_name);

  get diagnostics v_inserted = row_count;

  select count(*) into v_total from public.role_field_permissions;

  raise notice 'BACKFILL: % active field(s) x % role(s) = % expected rows', v_active, v_roles, v_active * v_roles;
  raise notice 'BACKFILL: % row(s) inserted as preserved_default (visible, as today); % rows in the table now', v_inserted, v_total;
  raise notice 'BACKFILL: existing roles keep their current visibility. New roles are closed by 20261216147000.';
end
$backfill$;

-- Self-check: no role is left without a row for an active field, and every open row carries a reason.
do $chk$
declare
  v_missing int;
  v_open_without_reason int;
  v_preserved int;
  v_decisions int;
begin
  select count(*) into v_missing
    from public.custom_roles cr
    cross join public.field_catalog fc
   where fc.is_active
     and fc.reader = 'client'
     and not exists (
       select 1 from public.role_field_permissions p
        where p.role_id = cr.id
          and p.section = fc.section
          and p.field_name = fc.field_name);

  if v_missing > 0 then
    raise exception 'CHECK FAILED: % (role, field) pair(s) still have no row; absence would read as visible after the flip', v_missing;
  end if;

  select count(*) into v_open_without_reason
    from public.role_field_permissions p
   where p.can_view is true
     and (p.reason is null or btrim(p.reason) = '');

  if v_open_without_reason > 0 then
    raise exception 'CHECK FAILED: % open row(s) carry no reason', v_open_without_reason;
  end if;

  select count(*) filter (where r.is_decision = false), count(*) filter (where r.is_decision = true)
    into v_preserved, v_decisions
    from public.role_field_permissions p
    join public.field_permission_reasons r on r.code = p.reason;

  raise notice 'CHECK OK: every role has a row for every active field';
  raise notice 'CHECK OK: open rows split % preserved / % real decision(s) — the report must show them separately',
    v_preserved, v_decisions;
end
$chk$;
