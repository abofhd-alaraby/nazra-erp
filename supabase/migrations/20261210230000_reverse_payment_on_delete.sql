-- 20261210230000_reverse_payment_on_delete.sql · sha256(lines 2..N) = 3f0b5ff7becb7cd781f2f559ebd825c88bf325071a009ac18e3d8440189fbdaf
--
-- repo_sync: public.reverse_payment_on_delete() — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.reverse_payment_on_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM set_config('app.writer', 'reverse_payment_on_delete', true);
  -- paid_amount / payment_status are NOT written here any more.
  -- trg_sync_invoice_paid_amount (AFTER DELETE on payments) recomputes the exact value from
  -- SUM(payments) + confirmed credit notes, so the decrement that used to live here was a
  -- second writer racing the same columns. One writer only.
  RETURN OLD;
END;
$function$;

do $v$
declare v text; n int; acl text; ex boolean;
begin
  select md5(p.prosrc), octet_length(p.prosrc),
         coalesce(array_to_string(p.proacl, ' | '), '<default: PUBLIC EXECUTE>'),
         has_function_privilege('public.reverse_payment_on_delete()', 'EXECUTE')
    into v, n, acl, ex
    from pg_proc p where p.oid = 'public.reverse_payment_on_delete()'::regprocedure;
  raise notice 'ACL %: current_user=% session_user=% has_function_privilege=% proacl=%', 'public.reverse_payment_on_delete()', current_user, session_user, ex, acl;
  if v is distinct from 'ee7ab217d6cf2b36d7103efc4c1c45ed' then
    raise exception 'VERIFY public.reverse_payment_on_delete(): md5(prosrc) = % (expected ee7ab217d6cf2b36d7103efc4c1c45ed)', coalesce(v, 'MISSING');
  end if;
  if n is distinct from 407 then
    raise exception 'VERIFY public.reverse_payment_on_delete(): octet_length = % (expected 407)', n;
  end if;
  raise notice 'VERIFY ok: public.reverse_payment_on_delete() body == published (md5 %, % bytes)', v, n;
end
$v$;

COMMIT;
