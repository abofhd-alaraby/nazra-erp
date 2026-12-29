-- H19 · 7.7ب — customers_safe: الشرط المشترك (has_role OR check_section_permission) يُحسب مرة واحدة لكل استعلام
-- القياس على 40 صفًا، RLS مفعّل، وسيط 5 مرات، من جانب الخادم (2026-12-29):
--   A مسح فقط 1.21ms · B الـview الحالية 2.85ms · C الـview باللفّ 1.43ms · D بحث العملاء 7.13ms · E بعد 1.69ms
-- تحكم سالب (ملف control.sql منفصل): نفس الجسم بلا لفّ = 2.85ms ⇒ الفرق من اللفّ وحده.
-- اللفّ على الشرط كاملًا (OR) لا على الـCASE، فلا اقتران بأي عمود صف.
-- security_invoker=true صريح ومُتحقَّق كخاصية على الـview قبل وبعد.
-- بصمة (تعريف + خصائص + صلاحيات) قبل: ac28654510332f110755dd684e1f3224 · بعد: 7c23f1a32dc6c1feef176e2cef15d785
-- md5 تعريف الـview قبل: dff395599c71eec10252e75b7d6a808b · بعد: 63cbf35dc3b711980c15ce57854130ad
-- لا begin/commit داخل الملف: الرانر يدير المعاملة.
do $pre$
declare d text; o text[];
begin
  select pg_get_viewdef('public.customers_safe'::regclass, true) into d;
  select reloptions into o from pg_class where relname='customers_safe';
  if md5(btrim(rtrim(d,';'))) <> 'dff395599c71eec10252e75b7d6a808b' then
    raise exception 'PRECHECK: customers_safe definition is not the expected pre-fix state; refusing';
  end if;
  if not ('security_invoker=true' = any(o)) then
    raise exception 'PRECHECK: security_invoker is off; refusing to touch a view that bypasses RLS';
  end if;
end $pre$;

create or replace view public.customers_safe with (security_invoker = true) as
SELECT id,
    tenant_id,
    name,
    customer_type,
    vip_level,
    category_id,
    governorate,
    city,
    current_balance,
    credit_limit,
    discount_percentage,
    payment_terms_days,
    preferred_payment_method,
    tax_number,
    is_active,
    image_url,
    contact_person,
    contact_person_role,
        CASE
            WHEN (select has_role(auth.uid(), 'admin'::app_role) OR check_section_permission(auth.uid(), 'customers'::text, 'edit'::text)) THEN phone
            ELSE
            CASE
                WHEN phone IS NULL THEN NULL::text
                ELSE repeat('*'::text, GREATEST(length(phone) - 4, 0)) || "right"(phone, 4)
            END
        END AS phone,
        CASE
            WHEN (select has_role(auth.uid(), 'admin'::app_role) OR check_section_permission(auth.uid(), 'customers'::text, 'edit'::text)) THEN phone2
            ELSE
            CASE
                WHEN phone2 IS NULL THEN NULL::text
                ELSE repeat('*'::text, GREATEST(length(phone2) - 4, 0)) || "right"(phone2, 4)
            END
        END AS phone2,
        CASE
            WHEN (select has_role(auth.uid(), 'admin'::app_role) OR check_section_permission(auth.uid(), 'customers'::text, 'edit'::text)) THEN email
            ELSE
            CASE
                WHEN email IS NULL OR POSITION(('@'::text) IN (email)) = 0 THEN NULL::text
                ELSE ("left"(email, 1) || '***@'::text) || split_part(email, '@'::text, 2)
            END
        END AS email,
    notes,
    created_at,
    updated_at,
    last_activity_at,
    last_transaction_date
   FROM customers c
  WHERE tenant_id = get_current_tenant();

do $post$
declare d text; o text[];
begin
  select pg_get_viewdef('public.customers_safe'::regclass, true) into d;
  select reloptions into o from pg_class where relname='customers_safe';
  if md5(btrim(rtrim(d,';'))) <> '63cbf35dc3b711980c15ce57854130ad' then
    raise exception 'POSTCHECK: view definition after replace is not the wrapped definition';
  end if;
  if not ('security_invoker=true' = any(o)) then
    raise exception 'POSTCHECK: security_invoker lost after replace';
  end if;
end $post$;
