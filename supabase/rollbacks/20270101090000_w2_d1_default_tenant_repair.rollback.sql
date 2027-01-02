-- تراجع مسار إصلاح العضوية الافتراضية (مراجعة #101، البند ٧).
-- الدالة بتتشال بالكامل: مفيش أثر بيانات (الدالة مابتكتبش صفوف بنفسها إلا is_default).
--
-- (٢ يناير) **الملف ده كان بلا أثر**: كان بيدوّر على `ensure_default_tenant()`
-- بتوقيع فاضي، والدالة اتعرّفت `ensure_default_tenant(_dry_run boolean default false)`.
-- و`if exists` خلّت الأمر يعدّي بصمت، فالدالة فضلت موجودة بعد «التراجع» — أول قياس
-- حقيقي للملف (M7) هو اللي كشفها. التواقيع الاتنين بيتشالوا: الحالي، والفاضي لو
-- نسخة قديمة كانت عملته.
begin;
drop function if exists public.ensure_default_tenant(boolean);
drop function if exists public.ensure_default_tenant();
commit;
