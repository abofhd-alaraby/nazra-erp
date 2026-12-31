-- RET4120 — تحويل حساب مرتجعات المبيعات من 4100 إلى 4120.
--
-- المشكلة المقاسة: 4100 عليه 21 سطر مدين 301,265 كلهم من credit_note، و4120 صفر سطر.
-- يعني المرتجع مدفون جوه الإيراد بدل ما يبان في سطر لوحده.
--
-- الأثر على التقارير (مقاس): 4100 مدين بيتحوّل من 301,265 إلى صفر.
--   تقرير بيجمع 4100 لوحده ⇒ الإيراد بيظهر أعلى بـ301,265.
--   تقرير بيجمع 4100 + 4120 ⇒ مفيش تغيير.
--
-- وensure_credit_note_posting_accounts بترجّع الخريطة لـ4100 لو اتنادت (ON CONFLICT DO UPDATE)
-- وبتعمل حساب جديد بكود 4100 لو مش موجود — الاتنين بيتصلحوا هنا، وإلا التحويل بيترجع في أول نداء.

begin;

update public.posting_account_map pam
   set account_id = c.id,
       updated_at = now()
  from public.chart_of_accounts c
 where pam.posting_key = 'SALES_RETURNS'
   and c.tenant_id = pam.tenant_id
   and c.code = '4120';

do $$
declare v_bad int;
begin
  select count(*) into v_bad
    from public.posting_account_map pam
    join public.chart_of_accounts c on c.id = pam.account_id
   where pam.posting_key = 'SALES_RETURNS' and c.code <> '4120';
  if v_bad > 0 then
    raise exception 'RET4120_INCOMPLETE: % خريطة لسه مش على 4120', v_bad;
  end if;
end $$;

create or replace function public.ensure_credit_note_posting_accounts()
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- RET4120: حساب مرتجعات المبيعات هو 4120، مش 4100 (4100 هو إيرادات المبيعات).
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4120' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4120', 'مرتجع مبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;

commit;
