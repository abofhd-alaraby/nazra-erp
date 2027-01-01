-- Rollback: settle_invoices_atomic ماكانتش في المستودع قبل كده، فالتراجع بيشيلها.
-- تحذير: على قاعدة المنشورة التراجع ده بيحذف دالة شغّالة. متشغّلوش هناك.
do $pre$
declare _len int;
begin
  select length(p.prosrc) into _len from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname='public' and p.proname='settle_invoices_atomic';
  if _len is null then raise notice 'SYNC rollback: الدالة مش موجودة أصلًا — مفيش تغيير.'; return; end if;
  if _len is distinct from 5209 then
    raise exception 'SYNC ROLLBACK ABORTED: النص الحالي % حرف — مش النسخة اللي أنشأها الـsync.', _len;
  end if;
end $pre$;
drop function if exists public.settle_invoices_atomic(jsonb);
do $post$ begin raise notice 'SYNC rollback: settle_invoices_atomic اتشالت'; end $post$;
