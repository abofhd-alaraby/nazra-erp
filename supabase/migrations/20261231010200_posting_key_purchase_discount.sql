-- 20261231010200_posting_key_purchase_discount.sql
--
-- الغرض: توسيع قيد posting_account_map_key_chk بمفتاح PURCHASE_DISCOUNT.
--
-- ليه: القياس على نسخة مطابقة للمنشورة طلّع إن provision_tenant بيفشل بـ
-- posting_account_map_key_chk. البحث في الطبقات التلاتة:
--   * دوال المنشورة: مفتاح PURCHASE_DISCOUNT بيتكتب في مكانين مستقلين —
--     private.provision_tenant_core وpublic.ensure_logistics_posting_accounts
--     (الاتنين بيكتبوا صف في posting_account_map بنفس المفتاح).
--   * ميجريشنز المستودع: 20260506052159 (بيزرع الحساب 4.2.2) و20260506051935
--     (بيقراه عبر resolve_posting_account) و20261228210000 و20261230021000.
--   * كود التطبيق: صفر موضع.
-- القيد قايمة مفاتيح مسموحة، واتنين من دوال المنشورة بيكتبوا مفتاح مش فيها ⇒
-- القيد هو اللي متأخر، ويتوسّع. (لو كان مستخدم في provision_tenant_core بس،
-- كان الاتجاه العكس: المفتاح يتشال من الدالة.)
--
-- مفاتيح تانية بيكتبها provision_tenant_core: GR_IR_CLEARING · INVENTORY ·
-- SALES_RETURNS · VAT_RECEIVABLE — كلها موجودة في القيد. مفيش ناقص تاني.
--
-- البصمة المرجعية للقيد على المنشورة:
--   83b55ede42e24c5703b61567d2fdb524 (١٤ مفتاح)
-- بعد التطبيق: ١٥ مفتاح.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $guard$
declare
  v_def text;
  v_md5 text;
begin
  v_def := pg_get_constraintdef((select oid from pg_constraint where conname = 'posting_account_map_key_chk'
                                  and conrelid = 'public.posting_account_map'::regclass));
  v_md5 := md5(v_def);
  raise notice 'KEYCONSTRAINT: db=%, md5=%', current_database(), v_md5;
  if v_def is null then
    raise exception 'KEYCONSTRAINT_GUARD: القيد posting_account_map_key_chk مش موجود';
  end if;
  if v_md5 <> '83b55ede42e24c5703b61567d2fdb524' and position('PURCHASE_DISCOUNT' in v_def) = 0 then
    -- قاعدة فيها بيانات = قاعدة حقيقية: الحارس بيفشل. قاعدة بناء من الصفر (مفيش
    -- مستخدمين ولا شركات) مفيش فيها «منشورة» تقارن بيها، فبتتخطى بنداء صريح
    -- SKIPPED بدل ما تعدّي في صمت.
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'KEYCONSTRAINT_GUARD: القيد اتغير عن المنشورة (md5=%)', v_md5;
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build posting_account_map_key_chk md5=%', v_md5;
  end if;
end
$guard$;

alter table public.posting_account_map drop constraint posting_account_map_key_chk;
alter table public.posting_account_map
  add constraint posting_account_map_key_chk check (posting_key = any (array[
    'AP', 'AR', 'BANK', 'CASH', 'COGS', 'EXPENSE_DEFAULT', 'GR_IR', 'GR_IR_CLEARING',
    'INVENTORY', 'PURCHASE_DISCOUNT', 'REVENUE', 'SALES_DISCOUNT', 'SALES_RETURNS',
    'VAT_PAYABLE', 'VAT_RECEIVABLE'
  ]));

do $post$
declare
  v_def text;
begin
  v_def := pg_get_constraintdef((select oid from pg_constraint where conname = 'posting_account_map_key_chk'
                                  and conrelid = 'public.posting_account_map'::regclass));
  if position('PURCHASE_DISCOUNT' in v_def) = 0 then
    raise exception 'KEYCONSTRAINT_POST: المفتاح مش في القيد بعد التطبيق';
  end if;
  raise notice 'KEYCONSTRAINT: القيد بقى ١٥ مفتاح';
end
$post$;
