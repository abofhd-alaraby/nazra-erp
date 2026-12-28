-- ============================================================================
-- repair_metrics_snapshot: حارس الكتابة زي باقي جداول الشركة
--
-- البوابة (scripts/audits/check-tenant-guard.mjs) بتطلب `trg_tenant_write_guard`
-- على أي جدول public فيه عمود tenant_id، أو إعفاء مكتوب في
-- private.tenant_guard_exempt. الجدول ده عنده tenant_id وقيد
-- (tenant_id is not null)، فمكانه مع المحميين مش مع المستثنيين.
--
-- الحارس نفسه public.guard_tenant_write()، ومصدره H01 (20261228210000). وH01
-- ممكن تكون لسه ما اتنفذتش على قاعدة معينة — على المنشورة بالذات. فالحزمة دي
-- **بتفحص وجود الدالة قبل ما تركب التريجر**:
--   · موجودة ⇒ التريجر بيتركب.
--   · مش موجودة ⇒ notice مسمّى والتخطي، ومفيش فشل.
--
-- والتخطي مقصود ومؤقت: على بناء من الصفر الدالة موجودة (H01 بتتنفذ قبل دي)،
-- والحزمة دي هي اللي بتغطي repair_metrics_snapshot لأن حلقة H01 بتلف على
-- الجداول اللي موجودة وقت تنفيذها والجدول ده بيتعمل بعدها. وعلى المنشورة H01
-- لما تتنفذ هتلاقي الجدول وتزرعله التريجر بنفسها.
--
-- القاعدة اللي الحزمة دي اتولدت منها: أي ميجريشن بيعتمد على كائن بيعمله ميجريشن
-- تاني لازم يفحص وجوده. الترتيب في الريبو مش ضمان إن الكائن موجود على كل قاعدة —
-- على المنشورة الترتيب مش بيتطبق زي الريبو.
--
-- الحارس بيعمل حاجة واحدة: بيمنع الكتابة لما تكون الشركة الحالية مش قابلة
-- للكتابة (read_only/انتهاء السماح). **وهو مش بيقارن tenant_id الصف بالشركة
-- الحالية** — التريجر statement-level ومش شايف الصفوف. عزل الصفوف بين الشركات
-- شغل RLS.
--
-- **رجوعها = رجوع H01.** مفيش ملف رجوع للحزمة دي، ومش محتاج: رجوع H01 بيلف على
-- كل `trg_tenant_write_guard` بالاسم فبيشيل ده معاهم.
--
-- **وحدّ الـprobe:** الحارس بيرجع `null` لما `auth.uid()` فاضي، والـprobe بيشتغل
-- بصلاحية الميجريشن — يعني الحارس مستحيل يشتغل جوّاه. اللي بيثبته: التريجر مركّب،
-- وبينادي الدالة الصح، ومش بيمنع الكتابة المشروعة. **مش بيثبت إنه بيمنع في
-- read_only** — ده محتاج جلسة مستخدم مصادَق في شركة حالتها read_only.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

do $guard$
begin
  if to_regprocedure('public.guard_tenant_write()') is null then
    raise notice 'TENANT_GUARD_ABSENT: guard_tenant_write() مش موجودة على القاعدة دي — التريجر اتخطى (H01 هيزرعه لما تتنفذ)';
    return;
  end if;

  execute 'drop trigger if exists trg_tenant_write_guard on public.repair_metrics_snapshot';
  execute 'create trigger trg_tenant_write_guard '
       || 'before insert or update or delete or truncate on public.repair_metrics_snapshot '
       || 'for each statement execute function public.guard_tenant_write()';
end $guard$;

-- الفحص: التريجر موجود وبينادي الدالة الصح، والكتابة المشروعة بتعدّي.
-- لو الدالة مش موجودة، التريجر مش موجود عن قصد — الفحص بيتخطى ويقول ليه.
do $probe$
declare
  _def text;
  _t uuid;
  _n int;
begin
  if to_regprocedure('public.guard_tenant_write()') is null then
    raise notice 'repair_metrics_snapshot: الحارس مش مركّب (guard_tenant_write مش موجودة) — الفحص اتخطى';
    return;
  end if;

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
