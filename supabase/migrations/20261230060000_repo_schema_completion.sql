-- =====================================================================
-- سدّ فجوات السكيما: ٨ أعمدة + ٣ كائنات + عرض.
--
-- السبب المقيس: `recompute_invoice_paid_amount` بتقرا `p.status`، والعمود
-- مش في الريبو — فأي insert في invoices بيرمي `column p.status does not exist`
-- على قاعدة مبنية من الميجريشنز لوحدها.
--
-- كل تعريف هنا مسحوب من كتالوج المنشورة (2026-12-30):
--   · payments(4)              ← 20261229144000_payments_status_and_cancellation
--   · document_posting_log(2)  ← 20261229145000_document_posting_log_event_key
--   · user_limit_overrides(2)  ← 20261229143000_ulo_suspended_cleared_columns
--   · private.migration_log    ← هذه الحزمة (أعمدة وقيود من information_schema/pg_constraint)
--   · money_gate_baseline      ← هذه الحزمة (نفس المصدر)
--   · العرضان                 ← 20261229181500_views_from_live (pg_get_viewdef)
--
-- idempotent بالكامل: add column if not exists · create table if not exists ·
-- create or replace view. القيود اللي بتستخدم الأعمدة دي مكانها 071000، مش هنا.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- =====================================================================

-- (١) الأعمدة الثمانية
alter table public.payments              add column if not exists status              text not null default 'active';
alter table public.payments              add column if not exists cancelled_at        timestamptz;
alter table public.payments              add column if not exists cancelled_by        uuid;
alter table public.payments              add column if not exists cancellation_reason text;
alter table public.document_posting_log  add column if not exists event_key           text;
alter table public.document_posting_log  add column if not exists posting_snapshot    jsonb;
alter table public.user_limit_overrides  add column if not exists suspended_at        timestamptz;
alter table public.user_limit_overrides  add column if not exists cleared_at          timestamptz;

-- (٢) private.migration_log
create schema if not exists private;
create table if not exists private.migration_log (
  id              bigserial   primary key,
  migration       text        not null,
  phase           text        not null,
  fingerprint     jsonb       not null,
  fingerprint_md5 text        not null,
  created_at      timestamptz not null default now()
);
do $c$ begin
  if not exists (select 1 from pg_constraint where conrelid='private.migration_log'::regclass and conname='migration_log_phase_check') then
    alter table private.migration_log add constraint migration_log_phase_check
      check (phase = any (array['before','after','rollback']::text[]));
  end if;
end $c$;

-- (٣) public.money_gate_baseline
create table if not exists public.money_gate_baseline (
  id         boolean     primary key default true,
  unguarded  integer     not null,
  updated_at timestamptz not null default now(),
  note       text
);
do $c$ begin
  if not exists (select 1 from pg_constraint where conrelid='public.money_gate_baseline'::regclass and conname='money_gate_baseline_single_row') then
    alter table public.money_gate_baseline add constraint money_gate_baseline_single_row check (id);
  end if;
end $c$;

create or replace view public.money_gate_unguarded as
 WITH fn AS (
         SELECT n.nspname AS schema_name,
            p.proname AS function_name,
            pg_get_function_identity_arguments(p.oid) AS arguments,
            pg_get_function_result(p.oid) AS result_type,
            COALESCE(p.prosrc, ''::text) AS body
           FROM pg_proc p
             JOIN pg_namespace n ON n.oid = p.pronamespace
          WHERE n.nspname = 'public'::name AND p.proname ~~ 'get\_%'::text
        ), money_words AS (
         SELECT fn.schema_name,
            fn.function_name,
            fn.arguments,
            fn.result_type,
            fn.body
           FROM fn
          WHERE fn.function_name ~* '(total|amount|balance|price|cost|revenue|aging|discount|credit|paid|due)'::text OR fn.body ~* '(total_amount|paid_amount|balance|price|cost|revenue|aging|discount|credit_limit)'::text
        )
 SELECT schema_name,
    function_name,
    arguments,
    result_type,
        CASE
            WHEN body ~~ '%NAZRA-MONEY-GATE%'::text OR body ~* 'can_view_money'::text THEN 'gated'::text
            WHEN body ~* '(is_platform_admin\s*\(|has_role[^;]*''(owner|super_admin)''|role\s*=\s*''(owner|super_admin)''|current_user\s*=\s*''(owner|super_admin)'')'::text THEN 'platform'::text
            ELSE 'UNGUARDED'::text
        END AS classification
   FROM money_words;

create or replace view public.v_invoice_totals_exceptions as
 SELECT i.tenant_id,
    i.id,
    i.created_at,
    i.approval_status,
    i.subtotal,
    COALESCE(sum(round(it.total_price, 2)), 0::numeric) AS lines_sum,
    i.total_amount,
    COALESCE(i.subtotal, 0::numeric) - COALESCE(i.discount_amount, 0::numeric) + COALESCE(i.tax_amount, 0::numeric) AS expected_total
   FROM invoices i
     LEFT JOIN invoice_items it ON it.invoice_id = i.id
  GROUP BY i.tenant_id, i.id, i.created_at, i.approval_status, i.subtotal, i.total_amount, i.discount_amount, i.tax_amount
 HAVING COALESCE(i.subtotal, 0::numeric) <> COALESCE(sum(round(it.total_price, 2)), 0::numeric) OR COALESCE(i.total_amount, 0::numeric) <> (COALESCE(i.subtotal, 0::numeric) - COALESCE(i.discount_amount, 0::numeric) + COALESCE(i.tax_amount, 0::numeric));
