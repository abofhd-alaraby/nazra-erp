-- H19 · 7.7ب — تحكم سالب. قراءة فقط: لا ينفّذ أي INSERT/UPDATE/DELETE ولا أي DDL،
-- ولا يغيّر أي حالة. آمن للتشغيل على أي قاعدة، بما فيها المنشورة. غرضه إعادة إنتاج الرقم فقط.
-- يقيس نفس جسم الـview مرتين: بلا لفّ (التحكم) وباللفّ (الإصلاح)، على نفس الصفوف ونفس الجلسة.
-- التشغيل: psql ... -f control.sql  (يحتاج claims لمستخدم مسجّل عبر request.jwt.claims)
-- المتوقع: النسخة الملفوفة أسرع، والفارق هو تكلفة التقنيع لكل صف.
\timing on
-- (1) التحكم: الجسم الحالي بلا لفّ
select count(*) from (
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
  WHERE tenant_id = get_current_tenant()
) v;

-- (2) الإصلاح: نفس الجسم باللفّ
select count(*) from (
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
  WHERE tenant_id = get_current_tenant()
) v;
