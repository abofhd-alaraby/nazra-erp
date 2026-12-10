-- 20261210250000_ensure_credit_note_posting_accounts.sql · sha256(lines 2..N) = e7bf776de4e8a466282270fa08c1d55e9459242a53960de967e7e63136a02990
--
-- repo_sync: public.ensure_credit_note_posting_accounts() — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.ensure_credit_note_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- Sales Returns account (contra-revenue)
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4100' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4100', 'مرتجعات المبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;

do $v$
declare v text; n int; acl text; ex boolean;
begin
  select md5(p.prosrc), octet_length(p.prosrc),
         coalesce(array_to_string(p.proacl, ' | '), '<default: PUBLIC EXECUTE>'),
         has_function_privilege('public.ensure_credit_note_posting_accounts()', 'EXECUTE')
    into v, n, acl, ex
    from pg_proc p where p.oid = 'public.ensure_credit_note_posting_accounts()'::regprocedure;
  raise notice 'ACL %: current_user=% session_user=% has_function_privilege=% proacl=%', 'public.ensure_credit_note_posting_accounts()', current_user, session_user, ex, acl;
  if v is distinct from 'de2750bea2ec1410cc6c3bfae4066fcd' then
    raise exception 'VERIFY public.ensure_credit_note_posting_accounts(): md5(prosrc) = % (expected de2750bea2ec1410cc6c3bfae4066fcd)', coalesce(v, 'MISSING');
  end if;
  if n is distinct from 1050 then
    raise exception 'VERIFY public.ensure_credit_note_posting_accounts(): octet_length = % (expected 1050)', n;
  end if;
  raise notice 'VERIFY ok: public.ensure_credit_note_posting_accounts() body == published (md5 %, % bytes)', v, n;
end
$v$;

COMMIT;
