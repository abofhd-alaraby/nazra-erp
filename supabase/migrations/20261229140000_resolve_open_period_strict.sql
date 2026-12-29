-- 20261229140000_resolve_open_period_strict.sql
-- ============================================================================
-- سبب الملف: `_resolve_open_period` موجودة في الريبو (20260506051935) بجسم فيه
-- fallback: لو مفيش فترة بتغطي التاريخ، بترجّع **آخر فترة مفتوحة** مهما كان
-- تاريخها. يعني مستند بتاريخ 2029 على قاعدة فيها فترة 2027 مفتوحة بيترحّل في
-- 2027 — قيد في فترة مش بتغطي تاريخه، وده عيب محاسبي مش تفصيلة.
-- وكمان الشرط على `status` مش موجود: الفترة اللي status='closed' وis_closed=false
-- (تعارض مقيس على الحيّة) بتتاخد كأنها مفتوحة.
--
-- القرار: الدالة تفضل موجودة (النداءات التلاتة في create_journal_for_goods_receipt
-- وcreate_journal_for_purchase_invoice وcreate_journal_for_delivery_note بتتعامل
-- مع NULL بـ{success:false, error:'no_open_fiscal_period'} — مقروء من الكود)،
-- بس تبقى **ضيّقة**: فترة واحدة بتغطي التاريخ، status='open'، وis_closed مش true.
-- مفيش فترة ⇒ NULL ⇒ المستند بيترفض بسبب واضح بدل ما يتسجل في الفترة الغلط.
--
-- الفرق عن المنشورة مقصود ومكتوب: المنشورة مفيهاش الدالة أصلًا، فالنداءات
-- التلاتة هناك بترمي 42883 جوّه EXCEPTION WHEN OTHERS وترجّع فشل صامت. الريبو
-- هنا أضيق وأصح، والفرق مسجّل في تقرير التثبيت.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create or replace function public._resolve_open_period(_tenant_id uuid, _date date)
returns uuid
language plpgsql
stable
set search_path to 'public'
as $function$
declare
  _pid uuid;
begin
  if _tenant_id is null or _date is null then
    return null;
  end if;

  select fp.id into _pid
    from public.fiscal_periods fp
   where fp.tenant_id = _tenant_id
     and fp.status = 'open'
     and fp.is_closed is not true
     and _date between fp.start_date and fp.end_date
   order by fp.start_date desc
   limit 1;

  return _pid;
end
$function$;

revoke execute on function public._resolve_open_period(uuid, date) from public, anon;
grant execute on function public._resolve_open_period(uuid, date) to authenticated, service_role;

-- فحص: فترة مغطّية بتترجع، وتاريخ بره كل الفترات بيرجع NULL (مش آخر فترة مفتوحة).
do $probe$
declare
  _t uuid; _p uuid; _miss uuid; _d date;
begin
  select fp.tenant_id, fp.id into _t, _p
    from public.fiscal_periods fp
   where fp.tenant_id is not null and fp.status = 'open' and fp.is_closed is not true
   limit 1;

  if _t is null then
    raise notice 'resolve_open_period probe: مفيش فترة لمستأجر — الفحص اتخطى';
    return;
  end if;

  select fp.start_date into _d from public.fiscal_periods fp where fp.id = _p;
  if public._resolve_open_period(_t, _d) is null then
    raise exception 'RESOLVE_OPEN_PERIOD_PROBE: التاريخ % جوّه فترة مفتوحة والدالة رجّعت NULL', _d;
  end if;

  _miss := public._resolve_open_period(_t, date '2099-06-15');
  if _miss is not null then
    raise exception 'RESOLVE_OPEN_PERIOD_PROBE: تاريخ 2099 رجّع فترة % — الـfallback لسه موجود', _miss;
  end if;

  raise notice 'resolve_open_period: ضيّقة · تغطية التاريخ بس · مفيش fallback';
end $probe$;
