-- rollback: 20261231130000_money_impl_from_latest
-- (مراجعة #100، البند ٤) التراجع بقى **بيرجّع** الجسم الداخلي من لقطة اتاخدت
-- وقت التطبيق، بدل ما يبقى حارس بصمة على الغلاف العام وبس. الحارس القديم كان
-- بيقيس دالة تانية غير اللي الحزمة بتكتبها، وما كانش بيلمس الجسم الداخلي
-- خالص — فالدالة كانت بتفضل بعد الرجوع بلا أي أثر في التراجع.
--
-- البصمتين (الجسم بعد الحزمة · الغلاف وقت الحزمة) مسجلين في اللقطة نفسها،
-- مش ثابتين مكتوبين بالإيد: الثابت المكتوب بالإيد بيبقى قديم أول ما الغلاف
-- يتولّد من جديد، والتراجع ساعتها يرفض غلط.
BEGIN;

-- حارس: مفيش كتابة فوق تعريف أحدث. اللقطة لازم تكون موجودة — مفيش تخمين.
do $moneyguard$
declare
  r record;
  v_now text;
  v_wrap text;
begin
  if to_regclass('private.w2money_impl_snapshot') is null then
    raise exception 'rollback 20261231130000: لقطة الجسم الداخلي مش موجودة — مش هخمّن';
  end if;

  select * into r from private.w2money_impl_snapshot where run_tag = 'MONEY-IMPL-20261231130000';
  if not found then
    raise exception 'rollback 20261231130000: مفيش صف لقطة للتشغيل ده — مش هخمّن';
  end if;

  if to_regprocedure(r.target_signature) is null then
    raise exception 'rollback 20261231130000: الهدف المسجل % مش موجود', r.target_signature;
  end if;

  v_now := md5(pg_get_functiondef(to_regprocedure(r.target_signature)));
  if r.post_fingerprint is not null and v_now is distinct from r.post_fingerprint then
    raise exception 'rollback 20261231130000: بصمة % اتغيرت بعد الحزمة — المتوقعة % والموجودة % — الرجوع متوقف',
      r.target_signature, r.post_fingerprint, v_now;
  end if;

  if r.wrapper_signature is not null and to_regprocedure(r.wrapper_signature) is not null then
    v_wrap := md5(pg_get_functiondef(to_regprocedure(r.wrapper_signature)));
    if r.wrapper_fingerprint is not null and v_wrap is distinct from r.wrapper_fingerprint then
      raise exception 'rollback 20261231130000: الغلاف اتغير بعد الحزمة — المتوقعة % والموجودة % — الرجوع متوقف',
        r.wrapper_fingerprint, v_wrap;
    end if;
  end if;
end $moneyguard$;

-- الاستعادة: الجسم اللي كان موجود قبل الحزمة يرجع تعريفه بالحرف؛ ولو ما كانش
-- موجود أصلًا، التراجع بيشيله. وبعدها جدول اللقطة نفسه بيتشال — سيبانه كان
-- بيسيب تعريف الدالة القديم محفوظ في القاعدة بعد التراجع.
do $moneyimpl$
declare
  r record;
  _target constant text := 'public._money_impl_get_dashboard_overview()';
begin
  if to_regclass('private.w2money_impl_snapshot') is null then
    raise exception 'rollback 20261231130000: لقطة الجسم الداخلي مش موجودة — مش هخمّن';
  end if;

  select * into r from private.w2money_impl_snapshot where run_tag = 'MONEY-IMPL-20261231130000';
  if not found then
    raise exception 'rollback 20261231130000: مفيش صف لقطة للتشغيل ده — مش هخمّن';
  end if;

  if to_regprocedure('public._money_impl_get_dashboard_overview()') is null then
    raise exception 'rollback 20261231130000: الهدف % مش موجود — مش هخمّن', _target;
  end if;

  if r.existed and r.definition is not null then
    execute r.definition;
    raise notice 'rollback 20261231130000: تعريف % اترجع من اللقطة', _target;
  else
    EXECUTE 'DROP FUNCTION public._money_impl_get_dashboard_overview()';
    raise notice 'rollback 20261231130000: % ما كانش موجود قبل الحزمة — اتشال', _target;
  end if;

  DROP TABLE private.w2money_impl_snapshot;
end $moneyimpl$;

COMMIT;
