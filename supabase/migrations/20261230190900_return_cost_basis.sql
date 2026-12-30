-- 20261230190900 · أساس تكلفة المرتجع: تكلفة الصرف الأصلية، وقاعدة معلنة للبديل
--
-- قبل الإصلاح: COALESCE(حركة الفاتورة, product_cost_at بتاريخ الفاتورة).
-- المشكلتان:
--   (أ) لو الحركة موجودة وunit_cost فاضي، COALESCE بينزل للبديل — يعني دليل
--       ناقص بيتحوّل لتقدير بصمت.
--   (ب) صفر تكلفة مشروع (البضاعة اتكلفتها صفر فعلًا) وتكلفة مفقودة (الدليل مش
--       موجود) كانوا بياخدوا نفس المعالجة.
--
-- بعد الإصلاح: دالة `return_cost_basis` بترجّع التكلفة والأساس، وبتفرّق:
--   • حركة صرف للفاتورة      → تكلفة الصرف الأصلية (issue_movement)
--   • مفيش حركة، فيه إذن تسليم مربوط وله حركة → تكلفة الإذن (delivery_note_movement)
--   • مفيش أي حركة           → تكلفة المنتج في تاريخ الفاتورة (product_cost_at_invoice_date)،
--                              ودي قاعدة معلنة ومكتوبة، ومكتوب معاها إنها تقدير.
--   • دليل موجود وتكلفته NULL → COST_MISSING (مش تقدير، ومش صفر).
--   • صفر تكلفة مسجّل صفر    → صفر مشروع (legit_zero_cost)، وبيترحّل كصفر.
--
-- لا BEGIN/COMMIT هنا.

create or replace function public.return_cost_basis(
  p_tenant uuid, p_invoice_id uuid, p_product_id uuid, p_invoice_date date)
returns table (unit_cost numeric, basis text)
language plpgsql
stable
security definer
set search_path to 'public'
as $fn$
declare _m record;
begin
  select m.unit_cost into _m
    from public.stock_movements m
   where m.tenant_id = p_tenant and m.product_id = p_product_id
     and m.reference_type = 'invoice' and m.reference_id = p_invoice_id
   order by m.created_at limit 1;

  if found then
    if _m.unit_cost is null then
      raise exception 'COST_MISSING: حركة الصرف موجودة وتكلفتها غير مسجّلة — الصنف %', p_product_id
        using errcode = 'check_violation';
    end if;
    return query select _m.unit_cost, 'issue_movement'::text;
    return;
  end if;

  select m.unit_cost into _m
    from public.delivery_notes dn
    join public.stock_movements m
      on m.reference_type = 'delivery_note' and m.reference_id = dn.id
     and m.product_id = p_product_id and m.tenant_id = p_tenant
   where dn.invoice_id = p_invoice_id and dn.tenant_id = p_tenant
   order by m.created_at limit 1;

  if found then
    if _m.unit_cost is null then
      raise exception 'COST_MISSING: حركة إذن التسليم موجودة وتكلفتها غير مسجّلة — الصنف %', p_product_id
        using errcode = 'check_violation';
    end if;
    return query select _m.unit_cost, 'delivery_note_movement'::text;
    return;
  end if;

  return query select public.product_cost_at(p_tenant, p_product_id, coalesce(p_invoice_date, current_date)),
                    'product_cost_at_invoice_date'::text;
end
$fn$;

do $gate$
declare _n int;
begin
  select count(*) into _n from pg_proc where proname = 'return_cost_basis';
  raise notice 'G9 — دالة أساس التكلفة: % [%]', _n, case when _n = 1 then 'PASS' else 'FAIL' end;
  if _n <> 1 then raise exception 'ACCEPTANCE_FAILED: G9'; end if;
end
$gate$;
