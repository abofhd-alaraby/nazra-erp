-- INV-WH rollback — يرجّع السلوك مش الأرقام.
--
-- بيشيل التريجرين والدالتين. **الحركات اللي اتعملت بتفضل:** صفوف
-- stock_movements بمرجع invoice_void هي أحداث حقيقية حصلت، والتراجع مش بيمسح أثر.
-- الفواتير اللي اتعبّى فيها warehouse_id بتفضل متعبّية — القيمة صح في الحالتين.
--
-- الترتيب: التريجرين الأول (عشان ما يشتغلوش أثناء الرجوع)، بعدين الدوال.
begin;

drop trigger if exists trg_nz_invoice_reverse_stock on public.invoices;
drop trigger if exists trg_nz_invoice_set_warehouse  on public.invoices;

drop function if exists public.nz_invoice_reverse_stock();
drop function if exists public.nz_invoice_set_warehouse();
drop function if exists public.nz_default_warehouse(uuid);

commit;
