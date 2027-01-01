-- ============================================================================
-- W2-D1 · إثبات سلوكي إن الغلاف العام بينادي الجسم الداخلي فعلًا.
-- ----------------------------------------------------------------------------
-- ليه مش `revoke execute ... from authenticated`؟ لأن الغلاف `security definer`:
-- النداء الداخلي بيحصل بصلاحية المالك، فسحب المنحة من authenticated مابيمنعوش،
-- والنداء العام بينجح في الحالتين — الفحص بيبقى بلا معنى.
-- البديل القاطع: بنستبدل جسم الدالة الداخلية بجسم بيرمي استثناء معروف، وبننده
-- الدالة العامة. لو العامة غلاف بينادي الداخلي ⇒ الاستثناء بيطلع. لو عندها جسمها
-- ⇒ مفيش استثناء ⇒ فشل صريح.
-- كل ده جوه معاملة واحدة بتترجع، وبعده المقارنة على المنح والتعريفات في السكربت.
-- المستخدم **أدمن مش مبيعات**: بوابة المال بترفض مستخدم بلا صلاحية مبالغ **قبل** ما
-- تنادي الجسم (`can_view_money` بترمي 42501)، فالفحص كان هيفشل لسبب مالوش علاقة
-- بالنداء. الأدمن بيعدّي البوابة ويوصل للجسم، فالاستثناء بتاعنا بيطلع منه.
-- المتغير المطلوب: uid (معرّف المستخدم).
-- ============================================================================
\set ON_ERROR_STOP 1
begin;

create or replace function public._money_impl_get_dashboard_overview()
returns jsonb language plpgsql as $probe$
begin
  raise exception 'W2D1_PROBE_IMPL_CALLED';
end $probe$;

set local role authenticated;
select set_config('request.jwt.claim.sub', :'uid', true);

do $q$
declare ok boolean := false;
begin
  begin
    perform public.get_dashboard_overview();
  exception when others then
    if sqlerrm like '%W2D1_PROBE_IMPL_CALLED%' then
      ok := true;
    else
      raise;
    end if;
  end;
  if not ok then
    raise exception 'W2D1_PROBE_NO_IMPL_CALL: النداء العام نجح رغم إن الجسم الداخلي بيرمي — الغلاف مش بينادي الجسم';
  end if;
  raise notice 'W2D1_PROBE_OK';
end $q$;

rollback;
