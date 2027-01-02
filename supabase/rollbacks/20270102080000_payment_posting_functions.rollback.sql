-- تراجع 20270102080000: إرجاع صلاحيات دوال ترحيل الدفعة لحالتها قبل الحزمة.
--
-- ممنوع الحذف افتراضيًا: الدوال التلاتة موجودة على المنشورة وشغّالة، و
-- process-payment بينادي create_payment_posted في كل دفعة. تراجع بيعمل drop
-- على قاعدة منشورة = كل دفعة بتفشل.
--
-- الحذف مسموح بس لما يتطلب صريح على بناء مؤقت:
--   select set_config('nazra.allow_drop_payment_functions','yes',false);
--
-- لا BEGIN/COMMIT هنا: المشغّل بيملك المعاملة.

do $$
begin
  if current_setting('nazra.allow_drop_payment_functions', true) is distinct from 'yes' then
    -- إرجاع الصلاحيات لحالة المنشورة: الدالة العامة للمستخدمين، والداخلية للمالك بس.
    revoke all on function public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid) from public, anon, authenticated;
    revoke all on function public._assert_cash_register(uuid, uuid) from public, anon, authenticated;
    revoke all on function public.create_payment_posted(jsonb) from public, anon;
    grant execute on function public.create_payment_posted(jsonb) to authenticated;
    raise notice 'ROLLBACK: الصلاحيات رجعت لحالة المنشورة، والدوال ما اتمسحتش (الحذف محتاج set_config).';
    return;
  end if;

  drop function if exists public.create_payment_posted(jsonb);
  drop function if exists public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid);
  drop function if exists public._assert_cash_register(uuid, uuid);
  raise notice 'ROLLBACK: الدوال التلاتة اتمسحت (set_config مفتوح).';
end $$;
