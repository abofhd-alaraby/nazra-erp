-- ACC-01 rollback — بيمشي على سجل الحالة اللي الحزمة كتبته، مش على معرّفات ثابتة.
--
-- الرجوع بيرجّع السلوك مش الأرقام: الحسابات اللي الحزمة زرعتها بتتشال، والربط اللي
-- عملته بيتفكّ. اللي كان موجود قبل الحزمة وبلا أب بيرجع بلا أب.
--
-- ١١) مفيش معرّف ثابت هنا: كله من private.acc01_log — (شركة، كود، حساب).
begin;

do $$
declare
  v_unbound int := 0;
  v_deleted int := 0;
begin
  -- ١) فكّ الربط اللي الحزمة عملته
  with upd as (
    update public.chart_of_accounts c
       set parent_id = null, updated_at = now()
      from private.acc01_log l
     where l.kind = 'bound' and c.id = l.account_id
    returning c.id
  )
  select count(*) into v_unbound from upd;

  -- ٢) شيل الحسابات اللي الحزمة زرعتها — الأبناء الأول (الـFK على الأب)، وبعدين الآباء
  with del as (
    delete from public.chart_of_accounts c
     using private.acc01_log l
     where l.kind = 'seeded' and c.id = l.account_id and l.code in ('1250','1290','4120')
    returning c.id
  )
  select count(*) into v_deleted from del;

  with del as (
    delete from public.chart_of_accounts c
     using private.acc01_log l
     where l.kind = 'seeded' and c.id = l.account_id and l.code in ('1100','4100')
    returning c.id
  )
  select count(*) + v_deleted into v_deleted from del;

  delete from private.acc01_log;

  raise notice 'ACC01 rollback: % ربط اتفكّ · % حساب اتشال', v_unbound, v_deleted;
end $$;

commit;
