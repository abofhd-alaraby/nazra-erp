-- preflight_capture_before.sql
--
-- التقاط التعريف السابق **قبل** أي تطبيق — عشان الرجوع يتحقق بالبصمة، مش بالافتراض.
--
-- يُشغَّل جوّه التنفيذ المصرّح به، **قبل** 20261225230000، بنفس دور التنفيذ:
--     psql -f preflight_capture_before.sql
--
-- بيكتب صف لكل كائن الحزمة بتلمسه في جدول `public.v16_preflight` (prosrc + md5 + طوله)،
-- وبيعمل سكيما منفصلة `v16_preflight_schema` عشان مايتلخبطش مع أي حاجة تانية.
-- الرجوع (20261225236000_…rollback.sql) بيقرا الجدول ده ويقارن؛ لو مفيش صف، بيقول كده
-- صريح بدل ما يفترض إن التعريف رجع صح.

BEGIN;

CREATE SCHEMA IF NOT EXISTS v16_preflight_schema;

CREATE TABLE IF NOT EXISTS v16_preflight_schema.object_fingerprint (
  object_kind text NOT NULL,           -- function | policy | index | trigger
  object_name text NOT NULL,
  identity    text NOT NULL DEFAULT '', -- توقيع الدالة أو اسم الجدول
  body_len    int,
  body_md5    text,
  captured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (object_kind, object_name, identity)
);

TRUNCATE v16_preflight_schema.object_fingerprint;

-- الدوال اللي الحزمة بتلمسها
INSERT INTO v16_preflight_schema.object_fingerprint (object_kind, object_name, identity, body_len, body_md5)
SELECT 'function', p.proname, pg_get_function_identity_arguments(p.oid), length(p.prosrc), md5(p.prosrc)
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'save_invoice_with_items', 'sync_payment_cash_movement', 'sync_expense_cash_movement',
     'prevent_posted_payment_mutation', '_has_posted_journal', 'post_document_atomic',
     'approve_invoice_posted', 'approve_expense_posted', 'record_payment_posted',
     'create_payment_posted', 'settle_invoices_atomic', '_payment_row_and_journal',
     '_assert_cash_register', 'force_client_expense_pending', 'block_client_expense_status_change'
   );

-- السياسات والفهارس والتريجرات اللي الحزمة بتلمسها
INSERT INTO v16_preflight_schema.object_fingerprint (object_kind, object_name, identity, body_len, body_md5)
SELECT 'policy', policyname, tablename, length(coalesce(qual,'')||'|'||coalesce(with_check,'')),
       md5(coalesce(qual,'')||'|'||coalesce(with_check,''))
  FROM pg_policies
 WHERE policyname IN ('zzz_no_direct_payment_insert','zzz_no_direct_cash_tx_insert');

INSERT INTO v16_preflight_schema.object_fingerprint (object_kind, object_name, identity, body_len, body_md5)
SELECT 'index', indexname, tablename, length(indexdef), md5(indexdef)
  FROM pg_indexes WHERE indexname = 'uq_cash_tx_payment_ref';

INSERT INTO v16_preflight_schema.object_fingerprint (object_kind, object_name, identity, body_len, body_md5)
SELECT 'trigger', t.tgname, c.relname, length(pg_get_triggerdef(t.oid)), md5(pg_get_triggerdef(t.oid))
  FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
 WHERE NOT t.tgisinternal
   AND t.tgname IN ('trg_sync_payment_cash_movement','trg_sync_expense_cash_movement',
                    'trg_prevent_posted_payment_mutation','zz_cash_write_freeze');

COMMIT;

-- ملخص الالتقاط
SELECT object_kind, count(*) AS captured
  FROM v16_preflight_schema.object_fingerprint GROUP BY 1 ORDER BY 1;
