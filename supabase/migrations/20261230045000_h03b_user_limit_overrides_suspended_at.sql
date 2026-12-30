-- =====================================================================
-- 20261230045000_h03b_user_limit_overrides_suspended_at.sql
--
-- انحراف سكيما: المنشورة فيها user_limit_overrides.suspended_at وcleared_at،
-- والريبو بيعمل ٩ أعمدة بس (20261209125000 سطر ١٠) ومفيش أي add column
-- للاتنين. يعني أي قاعدة مبنية من الريبو ناقصة عمودين — والقاعدة دي هي اللي
-- بتتبني في CI واللي بتتقاس عليها الاختبارات.
--
-- الأثر الفعلي: check_financial_limit (أحدث تعريف: 20261228174500) بتقرا
-- suspended_at، فكل نداء حقيقي بيرمي "column suspended_at does not exist" —
-- بما فيهم الشكل اللي الريبو نفسه بيستخدمه في 20260203052132. المنشورة
-- سليمة لأن العمود موجود فيها؛ العطل بيظهر على البناء النضيف بس.
--
-- cleared_at: مش مستخدم في أي دالة ولا في src (بحث في الريبو كله = صفر
-- نتيجة). موجود في المنشورة كبيانات سكيما، فبنضيفه عشان البناء يطابق.
--
-- if not exists عشان على المنشورة يبقى صفر أثر. مفيش تعديل على
-- 20261209125000 ولا على 20261228174500 (الاتنين متطبّقين).
--
-- الترتيب: 20261230045000 < 20261230050000 (H03 اللي بتعرّف الدالة) — فالأعمدة
-- موجودة قبل إنشاء الدالة في أي بناء نضيف.
-- =====================================================================

alter table public.user_limit_overrides
  add column if not exists suspended_at timestamptz,
  add column if not exists cleared_at   timestamptz;

comment on column public.user_limit_overrides.cleared_at is
  'وقت رفع الإيقاف/مسح التجاوز. مش مقروء في أي دالة في الريبو — موجود للتوافق مع المنشورة.';

comment on column public.user_limit_overrides.suspended_at is
  'إيقاف مستخدم من الاعتماد المالي: لو مش null، أي مبلغ > 0 بيترفض. '
  'مختلف عن tenants.suspended_at اللي بيوقف الشركة كلها.';

-- فهرس جزئي: البحث دايمًا عن الصفوف الموقوفة، وهي قليلة.
create index if not exists idx_user_limit_overrides_suspended
  on public.user_limit_overrides (tenant_id, user_id)
  where suspended_at is not null;
