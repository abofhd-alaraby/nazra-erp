-- H19 · 7.7ب — تحكم سالب على القاعدة المنشورة. قراءة فقط: لا DDL على أي كائن حقيقي، ولا كتابة، ولا تغيير حالة.
-- غرضه: إثبات أن الفرق بين الشكلين جاي من التقنيع نفسه، مش من المسح ولا من الفلترة.
--
-- ⚠ التقييم مُجبَر: كل استعلام بيرجّع قيمة واحدة (md5 لتجميع كل الأعمدة). لو استخدمنا count(*) البلانر بيلغي
--   تقييم أعمدة الـCASE لأنه محتاج عدد الصفوف بس — والقياس بيبقى 0.87ms للشكلين (شوف القسم 4)، يعني مفيش تقنيع اتقاس.
--   ده كان عيب في النسخة الأولى من الملف ده، واتصلح.
--
-- التشغيل: psql ... -f customers_safe_view_control.sql   (محتاج claims لمستخدم مسجّل عبر request.jwt.claims)
-- التوقيت في القسم 5 من السيرفر (clock_timestamp داخل DO)، 7 تشغيلات، والوسيط هو المُبلَّغ.

-- (1) التحكم: الجسم بلا لفّ، تقنيع مُصلَح
select md5(string_agg(v::text, '|' order by v.id)) as fingerprint_unwrapped from (
SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL WHEN length(c.phone) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL WHEN length(c.phone2) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant()
) v;

-- (2) الإصلاح: نفس الجسم باللفّ، نفس التقنيع
select md5(string_agg(v::text, '|' order by v.id)) as fingerprint_wrapped from (
SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL WHEN length(c.phone) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL WHEN length(c.phone2) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant()
) v;

-- (3) تكلفة إصلاح التقنيع وحدها: ملفوف بالتقنيع القديم مقابل ملفوف بالجديد
select md5(string_agg(v::text, '|' order by v.id)) as fingerprint_wrapped_old_mask from (
SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone) - 4, 0)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone2) - 4, 0)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant()
) v;

-- (4) الشكل الغلط — للتوضيح فقط: count(*) بيلغي تقييم التعبيرات، والناتج واحد للشكلين (≈0.87ms)
select count(*) as count_form_unwrapped from ( SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL WHEN length(c.phone) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL WHEN length(c.phone2) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant() ) v;
select count(*) as count_form_wrapped   from ( SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL WHEN length(c.phone) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL WHEN length(c.phone2) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant() ) v;

-- (5) القياس من السيرفر: 7 تشغيلات بعد تشغيلين تسخين، والوسيط
do $m$
declare
  bodies text[] := array[$q$SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL WHEN length(c.phone) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL WHEN length(c.phone2) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN has_role(auth.uid(), 'admin'::app_role)
      OR check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant()$q$, $q$SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL WHEN length(c.phone) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL WHEN length(c.phone2) <= 4 THEN repeat('*', 4) ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant()$q$, $q$SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone) - 4, 0)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone2) - 4, 0)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN (select has_role(auth.uid(), 'admin'::app_role)
           OR check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = get_current_tenant()$q$];
  labels text[] := array['unwrapped_new','wrapped_new','wrapped_old'];
  arr double precision[];
  t0 timestamptz;
  i int; k int;
  med double precision; mn double precision; mx double precision;
  res text := '';
begin
  for k in 1..3 loop
    arr := array[]::double precision[];
    for i in 1..9 loop
      t0 := clock_timestamp();
      execute 'select md5(string_agg(v::text, ''|'' order by v.id)) from (' || bodies[k] || ') v';
      if i > 2 then
        arr := arr || (extract(epoch from clock_timestamp() - t0) * 1000);
      end if;
    end loop;
    select percentile_cont(0.5) within group (order by x), min(x), max(x) into med, mn, mx from unnest(arr) x;
    res := res || format('%s: median %s ms (min %s, max %s)%s', labels[k],
                         round(med::numeric, 3), round(mn::numeric, 3), round(mx::numeric, 3), chr(10));
  end loop;
  raise notice 'server-side, 7 measured runs, median:%', chr(10) || res;
end $m$;
