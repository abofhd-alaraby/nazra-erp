-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: e1edba3506dc6af5af5767822ea1cca523b9dea953aa6e4b20c8d48aa69d56ff

-- ============================================================================
-- رجوع 20261229030000_post_manual_journal
--
-- الدالة بتتشال. القيود اللي اترحّلت بيها بتفضل مرحّلة — الرجوع مش بيرجّع حالة
-- القيود، بيرجّع القدرة. إرجاع قيد مرحّل لـdraft كان هيمسح أثر ترحيل حقيقي.
--
-- المفتاح accounting.manual_journal بيطلع من permission_catalog مع الدالة.
--
-- ⚠ بعد الرجوع، التطبيق لازم إما يرجع لتحديث مباشر على journals (وهيفشل لو
--   حزمة سحب الكتابة من authenticated نزلت)، أو يقفل الترحيل اليدوي. الرجوع
--   هنا بيسيب الترحيل اليدوي مقفول عن قصد، ومش بيفتح باب الكتابة المباشرة.
--
-- مفيش تحكم معاملة: الرانر بيملك المعاملة.
-- ============================================================================

DROP FUNCTION IF EXISTS public.post_manual_journal(uuid);

-- المفتاح بيطلع مع الدالة: مفتاح في الكتالوج من غير اللي بيستخدمه هو صلاحية معلّقة
delete from public.permission_catalog where key = 'accounting.manual_journal';

do $check$
begin
  if to_regprocedure('public.post_manual_journal(uuid)') is not null then
    raise exception 'ROLLBACK INCOMPLETE: post_manual_journal لسه موجودة';
  end if;
  if exists (select 1 from public.permission_catalog where key = 'accounting.manual_journal') then
    raise exception 'ROLLBACK INCOMPLETE: مفتاح accounting.manual_journal لسه في permission_catalog';
  end if;
  raise notice 'رجوع post_manual_journal: الدالة اتشالت، والقيود المرحّلة سايبينها مرحّلة';
end $check$;
