-- rollback: 20261231130000_money_impl_from_latest
-- حارس البصمة: كل جسم متسجل بmd5 وقت التوليد. لو اتغيّر بعده، الرجوع يرفض
-- ويطبع البصمتين بدل ما يستبدل تعريف أحدث بلا ما حد يعرف.
begin;
do $fp$
declare r record; v_now text;
begin
  for r in select * from (values
    ('public.get_dashboard_overview()', 'd50ec82136e681625d9593e7f0573f7b')
  ) as t(sig, want) loop
    execute format('select md5(pg_get_functiondef(%L::regprocedure))', r.sig) into v_now;
    if v_now is distinct from r.want then
      raise exception 'rollback 20261231130000: بصمة % اتغيرت — المتوقعة % والموجودة % — الرجوع متوقف', r.sig, r.want, v_now;
    end if;
  end loop;
end $fp$;
commit;
