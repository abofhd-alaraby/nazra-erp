-- H19 · 7.6 التخزين المؤقت — تحديث الـMV عند التغيّر فقط، مع شبكة أمان للتقادم
-- القياس (2026-12-28): التحديث الحالي يعمل كل 5 دقائق بلا شرط = 7082 مرة، متوسط 87.07ms،
-- مجموع 616,596ms = 27.3% من زمن قاعدة البيانات كله (pg_stat_statements منذ 2026-12-03).
-- المسار النظيف الجديد (لا تغيير): 0.205ms وسيطًا على الخادم (5 استدعاءات) — أسرع ~424 مرة.
-- شبكة الأمان: لو مرّت ساعة على آخر تحديث ناجح (أو كانت الـMV فارغة) يتم التحديث مهما كانت الأعداد،
-- فلا تبقى اللوحة قديمة للأبد بعد استرجاع أو تحديث فاشل أو حذف صف شركة.
-- لا يغيّر هذا الملف جدول الكرون: يبقى كل 5 دقائق، لكنه يصبح رخيصًا حين لا تتغير الأعداد.
begin;
set local lock_timeout='5s';

create or replace function public.refresh_mv_dashboard_counts()
returns void
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_dirty boolean;
  v_stale boolean;
begin
  -- الأعداد المخزّنة في الـMV تُقارن بالأعداد الحقيقية؛ التحديث يحدث فقط عند اختلاف.
  select exists (
    select 1 from public.tenants t
    where (select count(*) from public.customers  c where c.tenant_id = t.id) <> coalesce((select m.customers_count  from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.products   p where p.tenant_id = t.id) <> coalesce((select m.products_count   from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.invoices   i where i.tenant_id = t.id) <> coalesce((select m.invoices_count   from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.quotations q where q.tenant_id = t.id) <> coalesce((select m.quotations_count from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
  ) into v_dirty;

  -- شبكة الأمان: آخر تحديث ناجح أقدم من ساعة، أو لا توجد صفوف أصلًا.
  select coalesce(max(m.refreshed_at), 'epoch'::timestamptz) < now() - interval '1 hour'
  into v_stale
  from public.mv_dashboard_counts m;

  if not v_dirty and not v_stale then
    return;
  end if;

  begin
    refresh materialized view concurrently public.mv_dashboard_counts;
  exception when others then
    refresh materialized view public.mv_dashboard_counts;
  end;
end;
$fn$;

commit;
