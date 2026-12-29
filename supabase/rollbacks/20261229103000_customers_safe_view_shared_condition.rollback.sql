-- رجوع H19 · 7.7ب — إعادة customers_safe إلى تعريفها قبل الحزمة
-- يتحقق أولًا أن الـview في حالة ما بعد الحزمة (63cbf35dc3b711980c15ce57854130ad) ثم يعيد الحالة الأصلية (dff395599c71eec10252e75b7d6a808b).
-- بصمة بعد الرجوع: ac28654510332f110755dd684e1f3224
-- لا begin/commit داخل الملف: الرانر يدير المعاملة.
do $pre$
declare d text; o text[];
begin
  select pg_get_viewdef('public.customers_safe'::regclass, true) into d;
  select reloptions into o from pg_class where relname='customers_safe';
  if md5(btrim(rtrim(d,';'))) <> '63cbf35dc3b711980c15ce57854130ad' then
    raise exception 'PRECHECK: view is not in the post-fix state; refusing to roll back blindly';
  end if;
  if not ('security_invoker=true' = any(o)) then
    raise exception 'PRECHECK: security_invoker is off; refusing';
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
            WHEN has_role(auth.uid(), 'admin'::app_role) OR check_section_permission(auth.uid(), 'customers'::text, 'edit'::text) THEN phone
            ELSE
            CASE
                WHEN phone IS NULL THEN NULL::text
                ELSE repeat('*'::text, GREATEST(length(phone) - 4, 0)) || "right"(phone, 4)
            END
        END AS phone,
        CASE
            WHEN has_role(auth.uid(), 'admin'::app_role) OR check_section_permission(auth.uid(), 'customers'::text, 'edit'::text) THEN phone2
            ELSE
            CASE
                WHEN phone2 IS NULL THEN NULL::text
                ELSE repeat('*'::text, GREATEST(length(phone2) - 4, 0)) || "right"(phone2, 4)
            END
        END AS phone2,
        CASE
            WHEN has_role(auth.uid(), 'admin'::app_role) OR check_section_permission(auth.uid(), 'customers'::text, 'edit'::text) THEN email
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
