-- تراجع W2-D1: يرجّع تعريف الهدف المسجل من اللقطة بالحرف.
-- (مراجعة #96، المانع ٢) البصمة والاستعادة على **نفس هوية الهدف**:
-- في وضع الغلاف الهدف هو الجسم الداخلي، فالبصمة والكتابة لازم يروحوا عليه هو،
-- مش على الدالة العامة. الهوية محفوظة في اللقطة نفسها مش مستنتجة وقت التراجع.
begin;
do $$
declare d text; want text; cur text; _target text; _wrap text; _pub text;
begin
  if to_regclass('private.w2d1_definition_snapshot') is null then
    raise exception 'W2-D1 rollback: اللقطة مش موجودة — مش هخمّن';
  end if;
  select definition, post_fingerprint, target_signature, wrapper_signature
    into d, want, _target, _wrap
    from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000';
  if d is null then raise exception 'W2-D1 rollback: مفيش تعريف محفوظ'; end if;
  if _target is null then raise exception 'W2-D1 rollback: هوية الهدف مش مسجلة — مش هخمّن'; end if;
  if to_regprocedure(_target) is null then
    raise exception 'W2-D1 rollback: الهدف المسجل % مش موجود', _target;
  end if;

  -- (مراجعة #96، البند ٣/٣) حارس: لو تعريف الهدف اتغيّر بعد الحزمة، التراجع
  -- ميكتبش فوق تعريف أحدث. البصمة المسجلة هي تعريف اللي الحزمة كتبته بالظبط.
  cur := md5(pg_get_functiondef(to_regprocedure(_target)));
  if want is not null and cur <> want then
    raise exception 'W2-D1 rollback: تعريف الهدف % اتغيّر بعد الحزمة (بصمة %) — مش هكتب فوق تعريف أحدث', _target, cur;
  end if;

  -- الغلاف: كان موجود قبل الحزمة؟ لازم يبقى زي ما هو. غير كده الاستعادة بتحصل
  -- على طوبولوجيا مختلفة عن اللي الحزمة اشتغلت عليها.
  if _wrap is not null then
    _pub := md5(pg_get_functiondef('public.get_dashboard_overview()'::regprocedure));
    if _pub <> _wrap then
      raise exception 'W2-D1 rollback: الغلاف العام اتغيّر بعد الحزمة (بصمة %) — مش هرجّع على طوبولوجيا مختلفة', _pub;
    end if;
    if pg_get_functiondef('public.get_dashboard_overview()'::regprocedure) !~ '_money_impl_get_dashboard_overview' then
      raise exception 'W2-D1 rollback: الغلاف العام بقى مش بينادي الجسم الداخلي — مش هرجّع';
    end if;
  end if;

  -- (مراجعة #96) تحقق هوية الهدف المحفوظ قبل الاستعادة: النص المحفوظ لازم يعرّف
  -- الدالة اللي في target_signature بالظبط — مش أي دالة تانية.
  if d !~* ('function\s+public\.' || regexp_replace(replace(_target, '()', ''), '^public\.', '')) then
    raise exception 'W2-D1 rollback: التعريف المحفوظ مش بيعرّف الهدف المسجل % — مش هرجّع نص على دالة تانية', _target;
  end if;

  -- تعريف اللقطة بيسمّي الهدف بنفسه (الجسم الداخلي أو العامة)، فالاستعادة بتقع على نفس الهدف.
  execute d;
  raise notice 'W2-D1 rollback: أهداف معدّلة = [%] · الغلاف قبل الحزمة = %', _target, coalesce(_wrap, 'مفيش');
  raise notice 'W2-D1 rollback: التعريف اترجع على %', _target;
end $$;

-- (مراجعة #93، نفس المعيار): التراجع بيشيل الجدول اللي الحزمة أنشأته.
-- سيبان الجدول كان بيسيب تعريف الدالة القديم محفوظ في القاعدة بعد التراجع.
-- (مراجعة الشريك، تنازع اللقطة) الجدول ممكن يكون فيه لقطة حزمة W2-D1 تانية في نفس
-- الشجرة. التراجع بيمسح **صفوفه هو بس**، والجدول بيتشال لو فضل فاضي — مش بيمسح بيانات
-- حزمة تانية.
delete from private.w2d1_definition_snapshot where run_tag = 'W2-D1@20261231023000';
do $drop$
begin
  if to_regclass('private.w2d1_definition_snapshot') is not null
     and not exists (select 1 from private.w2d1_definition_snapshot) then
    drop table private.w2d1_definition_snapshot;
  end if;
end $drop$;

commit;
