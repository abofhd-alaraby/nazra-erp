/**
 * الأعمدة المسموحة للقراءة من public.customers.
 *
 * السبب: SELECT على مستوى الجدول مسحوب عن authenticated (20261217010000)،
 * والمنح بقى عمود-بعمود. العمودين credit_limit و current_balance مسحوبين
 * عن قصد، فأي select('*') بيرمي permission denied.
 *
 * القاعدة: أي قراءة من الجدول بتسمّي أعمدتها من القايمة دي. القيم المالية
 * اللي محتاجة تظهر بتيجي من customers_safe (مقنّعة) أو من الدوال المحروسة.
 */
export const CUSTOMER_COLUMNS = [
  "id",
  "name",
  "customer_type",
  "vip_level",
  "category_id",
  "phone",
  "phone2",
  "email",
  "image_url",
  "tax_number",
  "notes",
  "is_active",
  "created_at",
  "updated_at",
  "tenant_id",
  "governorate",
  "city",
  "discount_percentage",
  "contact_person",
  "contact_person_role",
  "payment_terms_days",
  "preferred_payment_method",
  "facebook_url",
  "website_url",
  "last_transaction_date",
  "total_purchases_cached",
  "invoice_count_cached",
  "last_activity_at",
  "price_list_id",
  "last_communication_at",
  "opening_balance",
] as const;

/**
 * جاهزة للاستخدام في select(...).
 * لازم نص حرفي (as const): supabase-js بيستنتج أنواع الأعمدة من نص الاستعلام
 * وقت الترجمة. لو مرّرنا string عادي بيرجع GenericStringError وكل الأنواع تنهار
 * (مقيس: tsc رمى أخطاء النوع قبل التصحيح ده).
 */
export const CUSTOMER_SELECT = CUSTOMER_COLUMNS.join(
  ", ",
) as "id, name, customer_type, vip_level, category_id, phone, phone2, email, image_url, tax_number, notes, is_active, created_at, updated_at, tenant_id, governorate, city, discount_percentage, contact_person, contact_person_role, payment_terms_days, preferred_payment_method, facebook_url, website_url, last_transaction_date, total_purchases_cached, invoice_count_cached, last_activity_at, price_list_id, last_communication_at, opening_balance";

/** مفاتيح ترتيب ممنوعة لأنها أعمدة مسحوبة الصلاحية */
export const CUSTOMER_FORBIDDEN_SORT_KEYS = [
  "credit_limit",
  "current_balance",
] as const;
