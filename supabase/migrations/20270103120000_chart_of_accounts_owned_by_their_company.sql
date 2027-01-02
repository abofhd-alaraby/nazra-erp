-- الدليل المحاسبي: كل حساب ليه شركة، وكل مفتاح ترحيل بيشاور على حساب شركته.
--
-- المنشورة (مقيسة على القاعدة المنشورة 2027-01-02، من الشريك): صفر حساب بـtenant_id = NULL،
-- ٣٢ حسابًا لكل شركة، وposting_account_map لكل شركة بيشاور على حساباتها هي
-- (CROSS_TENANT = 0 وMISSING_ACCOUNT = 0).
--
-- البناء من الميجريشنز (مقيس 2027-01-02 على بناء مرتّب بالتاريخ): ٢٧ حسابًا بلا شركة و٢ للشركة
-- الافتراضية، وكل مفاتيح الترحيل العشرة بتشاور على الحسابات العامة. النتيجة إن
-- recalc_account_balance بيرفض كل قيد للشركة الافتراضية بـNOT_FOUND، لأن حارسه بيسأل
-- «الحساب ده بتاع شركتك؟» والجواب «مش بتاع حد».
--
-- المصدر: 20260203063444_bfabe687-0666-48b9-a8c1-8c66a70d6dac.sql بيدخل الدليل بلا tenant_id.
-- الملف ده مش بيتعدل: اتنفّذ على المنشورة، وتعديل ملف منفّذ بيغيّر اللي القاعدة سجلته. الإصلاح
-- بيتكتب في ملف جديد بعد كل حاجة، فالبناء المرتّب بينتهي بالشكل الصح.
--
-- الترتيب: الملف ده آخر الميجريشنز، فبينفّذ بعد 20260203063444 (اللي بيعمل الحسابات) وبعد
-- 20270101211500 (اللي بيزرع مفاتيح الترحيل) — مقيس على بناء كامل مش مفترض.
do $mig$
declare
  _t        uuid;
  _moved    int := 0;
  _collided int := 0;
  _repoint  int := 0;
  _left     int := 0;
  _r        record;
begin
  if to_regclass('public.chart_of_accounts') is null then
    raise notice 'CHART_OWNER_SKIPPED: public.chart_of_accounts مش موجود';
    return;
  end if;

  -- الشركة الافتراضية: اللي الـslug بتاعها default، وإلا أقدم شركة. على بناء من الميجريشنز
  -- هي a0000000-…-0001، وعلى أي قاعدة فيها شركات حقيقية هي الشركة الافتراضية المزروعة.
  select t.id into _t
    from public.tenants t
   order by (t.slug = 'default') desc, t.created_at
   limit 1;

  if _t is null then
    raise notice 'CHART_OWNER_SKIPPED: مفيش شركة واحدة في القاعدة';
    return;
  end if;

  -- ١) الحسابات العامة اللي مالهاش توأم بنفس الكود في الشركة: تتسند للشركة.
  with moved as (
    update public.chart_of_accounts c
       set tenant_id = _t
     where c.tenant_id is null
       and not exists (
         select 1 from public.chart_of_accounts x
          where x.tenant_id = _t and x.code = c.code)
    returning 1
  )
  select count(*) into _moved from moved;

  -- ٢) اللي فاضل بلا شركة وليه توأم في الشركة: مفاتيح الترحيل بتتحول على التوأم، والحساب
  --    العام بيتشال لو مفيش قيد بيشاور عليه. لو فيه قيد، بيفضل ويطلع notice — مش بنمسح
  --    حساب وراه قيود عشان نرضّي عدّاد.
  for _r in
    select c.id, x.id as twin_id, c.code
      from public.chart_of_accounts c
      join public.chart_of_accounts x
        on x.tenant_id = _t and x.code = c.code
     where c.tenant_id is null
  loop
    _collided := _collided + 1;
    update public.posting_account_map m
       set account_id = _r.twin_id
     where m.account_id = _r.id;
    if not exists (select 1 from public.journal_entries e where e.account_id = _r.id) then
      delete from public.chart_of_accounts c where c.id = _r.id;
    else
      raise notice 'CHART_OWNER_KEPT: الحساب العام % (كود %) وراه قيود، مش هيتشال', _r.id, _r.code;
    end if;
  end loop;

  -- ٣) أي مفتاح ترحيل بيشاور على حساب شركة تانية: يتحول على حساب شركته بنفس الكود.
  with fixed as (
    update public.posting_account_map m
       set account_id = own.id
      from public.chart_of_accounts a,
           public.chart_of_accounts own
     where a.id = m.account_id
       and a.tenant_id is distinct from m.tenant_id
       and own.tenant_id = m.tenant_id
       and own.code = a.code
    returning 1
  )
  select count(*) into _repoint from fixed;

  -- ٤) التحقق: صفر حساب بلا شركة. لو فيه، البناء بيفشل بصوت عالي بدل ما يعدي بعدّاد.
  select count(*) into _left from public.chart_of_accounts where tenant_id is null;
  raise notice 'CHART_OWNER: % اتسندوا · % عندهم توأم · % مفتاح اتحول · % لسه بلا شركة',
    _moved, _collided, _repoint, _left;
  if _left > 0 then
    raise exception 'CHART_OWNER_FAILED: % حساب لسه بلا شركة — الشكل مش زي المنشورة', _left;
  end if;
end
$mig$;
