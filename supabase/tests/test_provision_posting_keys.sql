-- test_provision_posting_keys.sql
--
-- A freshly provisioned company must have an account for every posting key the code calls.
-- Before 20270101240000 it had five, so a sales invoice, a payment, an expense and a delivery
-- all failed after the provisioning reported success.
--
-- Run against a database built from the migrations, then read the NOTICEs. It rolls back.
BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.fixture_insert(p_schema text, p_table text, p_values jsonb)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE v_cols text[] := '{}'; v_vals text[] := '{}'; r record; v_val text;
BEGIN
  FOR r IN SELECT column_name, data_type, udt_name FROM information_schema.columns
            WHERE table_schema=p_schema AND table_name=p_table AND is_nullable='NO'
              AND column_default IS NULL AND NOT (p_values ? column_name) LOOP
    v_val := CASE WHEN r.data_type='uuid' THEN 'gen_random_uuid()'
                  WHEN r.data_type IN ('text','character varying') THEN quote_literal('fx-'||substr(md5(random()::text),1,10))
                  WHEN r.data_type='boolean' THEN 'false'
                  WHEN r.data_type IN ('integer','bigint','numeric') THEN '0'
                  WHEN r.data_type LIKE 'timestamp%' THEN 'now()'
                  ELSE NULL END;
    IF v_val IS NOT NULL THEN
      v_cols := v_cols || quote_ident(r.column_name); v_vals := v_vals || v_val;
    END IF;
  END LOOP;
  FOR r IN SELECT key, value FROM jsonb_each_text(p_values) LOOP
    v_cols := v_cols || quote_ident(r.key); v_vals := v_vals || quote_literal(r.value);
  END LOOP;
  EXECUTE format('INSERT INTO %I.%I (%s) VALUES (%s) ON CONFLICT DO NOTHING',
                 p_schema, p_table, array_to_string(v_cols,', '), array_to_string(v_vals,', '));
END $fn$;

SELECT pg_temp.fixture_insert('public','tenants', jsonb_build_object(
  'id','33333333-3333-3333-3333-333333333333','name','شركة تجهيز','slug','provision-test','domain','provision-test.example.test'));

-- The standard chart rows the provisioning seeds before it maps the keys.
INSERT INTO public.chart_of_accounts(tenant_id,code,name,account_type,normal_balance) VALUES
 ('33333333-3333-3333-3333-333333333333','1110','النقدية','asset','debit'),
 ('33333333-3333-3333-3333-333333333333','1120','البنك','asset','debit'),
 ('33333333-3333-3333-3333-333333333333','1130','ذمم العملاء','asset','debit'),
 ('33333333-3333-3333-3333-333333333333','2110','ذمم الموردين','liability','credit'),
 ('33333333-3333-3333-3333-333333333333','2120','ضريبة مستحقة','liability','credit'),
 ('33333333-3333-3333-3333-333333333333','1140','المخزون','asset','debit'),
 ('33333333-3333-3333-3333-333333333333','4100','إيرادات','revenue','credit'),
 ('33333333-3333-3333-3333-333333333333','5100','تكلفة المبيعات','expense','debit'),
 ('33333333-3333-3333-3333-333333333333','5900','مصروفات أخرى','expense','debit')
ON CONFLICT DO NOTHING;

-- 1. Every key the code calls resolves to an account of this company.
DO $$
DECLARE v_mapped int; v_missing text;
BEGIN
  v_mapped := private.seed_posting_accounts('33333333-3333-3333-3333-333333333333');
  PERFORM private.assert_posting_keys_complete('33333333-3333-3333-3333-333333333333');

  SELECT string_agg(k.pkey, ', ') INTO v_missing
    FROM (VALUES ('CASH'),('BANK'),('AR'),('AP'),('REVENUE'),('VAT_PAYABLE'),('SALES_RETURNS'),
                 ('COGS'),('EXPENSE_DEFAULT'),('SALES_DISCOUNT'),('INVENTORY'),('VAT_RECEIVABLE'),
                 ('GR_IR_CLEARING'),('PURCHASE_DISCOUNT'),('GR_IR')) AS k(pkey)
   WHERE NOT EXISTS (
     SELECT 1 FROM public.posting_account_map m
       JOIN public.chart_of_accounts c ON c.id = m.account_id
      WHERE m.tenant_id = '33333333-3333-3333-3333-333333333333' AND m.posting_key = k.pkey);

  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: no account for %', v_missing;
  END IF;
  IF v_mapped <> 15 THEN
    RAISE EXCEPTION 'FAIL: % keys resolved, expected 15', v_mapped;
  END IF;
  RAISE NOTICE 'PASS 1 all fifteen posting keys resolve to an account of the company';
END $$;

-- 2. Running it again changes nothing.
DO $$
DECLARE v_before int; v_after int;
BEGIN
  SELECT count(*) INTO v_before FROM public.posting_account_map WHERE tenant_id='33333333-3333-3333-3333-333333333333';
  PERFORM private.seed_posting_accounts('33333333-3333-3333-3333-333333333333');
  SELECT count(*) INTO v_after FROM public.posting_account_map WHERE tenant_id='33333333-3333-3333-3333-333333333333';
  IF v_before <> v_after THEN RAISE EXCEPTION 'FAIL: % then %', v_before, v_after; END IF;
  RAISE NOTICE 'PASS 2 the seed is idempotent';
END $$;

-- 3. The verification is per key: removing one key makes it name that key.
DO $$
DECLARE v_ok boolean := false;
BEGIN
  DELETE FROM public.posting_account_map
   WHERE tenant_id='33333333-3333-3333-3333-333333333333' AND posting_key='EXPENSE_DEFAULT';

  BEGIN
    PERFORM private.assert_posting_keys_complete('33333333-3333-3333-3333-333333333333');
    RAISE EXCEPTION 'FAIL: a company missing a key passed the check';
  EXCEPTION WHEN others THEN
    IF SQLERRM NOT LIKE 'POSTING_KEYS_MISSING%EXPENSE_DEFAULT%' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS 3 the verification names the missing key instead of counting rows';
END $$;

ROLLBACK;
