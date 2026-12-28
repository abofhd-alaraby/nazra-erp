-- ============================================================================
-- repair_metrics_snapshot: حارس الكتابة زي باقي جداول الشركة
--
-- البوابة (scripts/audits/check-tenant-guard.mjs) بتطلب `trg_tenant_write_guard`
-- على أي جدول public فيه عمود tenant_id، أو إعفاء مكتوب في
-- private.tenant_guard_exempt. الجدول ده عنده tenant_id وقيد
-- (tenant_id is not null)، فمكانه مع الـ٨٤ المحميين مش مع المستثنيين: الإعفاء
-- للجداول اللي مفيهاش بُعد شركة، مش للجداول اللي لسه ما اتغطتش.
--
-- الحارس نفسه public.guard_tenant_write()، وبيعمل حاجة واحدة: بيمنع الكتابة
-- لما تكون الشركة الحالية في وضع مش قابل للكتابة (read_only/انتهاء السماح).
-- **وهو مش بيقارن tenant_id الصف بالشركة الحالية** — التريجر statement-level،
-- ومش شايف الصفوف. عزل الصفوف بين الشركات شغل RLS، والجدول RLS مفعّلة عليه
-- بصفر سياسات، يعني غير المالك مش بيكتب فيه أصلًا.
--
-- الفحص جوّه الملف بيقيس اللي الحارس بيعمله فعلًا: كتابة مشروعة (مالك، من غير
-- جلسة مستخدم) لازم تعدّي. مفيش هنا محاكاة جلسة مستخدم مصادَق — عشان تعمل كده
-- محتاج مستخدم وعضوية وشركة بحالة معينة، وده بيحوّل الفحص لتجهيز بيانات مش
-- لفحص حارس. الحارس مربوط بنفس الدالة على ٨٤ جدول، فربطه هنا هو نفس الربط.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop trigger if exists trg_tenant_write_guard on public.repair_metrics_snapshot;
create trigger trg_tenant_write_guard
  before insert or update or delete or truncate on public.repair_metrics_snapshot
  for each statement execute function public.guard_tenant_write();

-- الفحص: التريجر موجود وبينادي الدالة الصح، والكتابة المشروعة بتعدّي.
do $probe$
declare
  _def text;
  _t uuid;
  _n int;
begin
  select pg_get_triggerdef(t.oid) into _def
    from pg_trigger t
   where t.tgrelid = 'public.repair_metrics_snapshot'::regclass
     and t.tgname = 'trg_tenant_write_guard'
     and not t.tgisinternal;

  if _def is null then
    raise exception 'WRITE_GUARD_MISSING: مفيش trg_tenant_write_guard على repair_metrics_snapshot';
  end if;
  if _def not like '%guard_tenant_write%' then
    raise exception 'WRITE_GUARD_WRONG_FUNCTION: التريجر بينادي دالة تانية — %', _def;
  end if;

  insert into public.tenants (name, slug, subscription_status)
  values ('__probe_rm_guard__', '__probe_rm_guard__', 'active')
  returning id into _t;

  insert into public.repair_metrics_snapshot (phase, metric, tenant_id, value)
  values ('__probe__', '__probe__', _t, 1);

  select count(*) into _n from public.repair_metrics_snapshot
   where tenant_id = _t and phase = '__probe__';
  if _n <> 1 then
    raise exception 'WRITE_GUARD_BLOCKED_LEGIT: الكتابة المشروعة ما وصلتش (%)', _n;
  end if;

  raise notice 'repair_metrics_snapshot: trg_tenant_write_guard مربوط بـguard_tenant_write · الكتابة المشروعة عدّت';
  raise exception 'PROBE_ROLLBACK';
exception
  when others then
    if sqlerrm = 'PROBE_ROLLBACK' then
      raise notice 'repair_metrics_snapshot guard probe rolled back';
    else
      raise;
    end if;
end $probe$;
