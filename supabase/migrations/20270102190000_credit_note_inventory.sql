-- 20270102190000_credit_note_inventory.sql
-- nz_cn_inventory_trigger + trg_nz_cn_inventory على public.credit_notes:
-- موجودين على القاعدة المنشورة وغايبين عن المستودع.
-- من غيرهم: إشعار دائن بيتغيّر لـconfirmed ومفيش قيد مخزون بيتعمل — بضاعة راجعة
-- بتفضل في المخزون وقيمة المخزون في الدفاتر مش بتتعدّل.
-- الدالة بتحوّل لـnz_post_credit_note_inventory(NEW.id) وهي موجودة على البناء أصلاً.
-- النص منسوخ من pg_get_functiondef على المنشورة كما هو.

CREATE OR REPLACE FUNCTION public.nz_cn_inventory_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if NEW.status = 'confirmed' and coalesce(OLD.status, '') is distinct from 'confirmed' then
    perform nz_post_credit_note_inventory(NEW.id);
  end if;
  return NEW;
end $function$

;
revoke all on function public.nz_cn_inventory_trigger() from public;
revoke all on function public.nz_cn_inventory_trigger() from anon, authenticated;

drop trigger if exists trg_nz_cn_inventory on public.credit_notes;
create trigger trg_nz_cn_inventory
  after update of status on public.credit_notes
  for each row execute function public.nz_cn_inventory_trigger();
