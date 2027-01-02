-- rollback: 20270102190000_credit_note_inventory
drop trigger if exists trg_nz_cn_inventory on public.credit_notes;
drop function if exists public.nz_cn_inventory_trigger();
