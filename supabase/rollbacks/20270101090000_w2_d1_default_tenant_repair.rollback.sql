-- تراجع مسار إصلاح العضوية الافتراضية (مراجعة #101، البند ٧).
-- الدالة بتتشال بالكامل: مفيش أثر بيانات (الدالة مابتكتبش صفوف بنفسها إلا is_default).
begin;
drop function if exists public.ensure_default_tenant();
commit;
