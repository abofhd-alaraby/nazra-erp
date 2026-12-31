-- COGS-01 — تكلفة المبيعة في قيد الفاتورة.
--
-- المشكلة المقاسة: صفر من 175 قيد فاتورة فيه سطر 5100 أو 1140.
-- القيد متوازن (3 أو 4 سطور)، فبوابة «قيد متوازن» بتعدّي — والمخزون ما بينقصش والهامش يطلع أعلى من الحقيقة.
--
-- الحل: دالة واحدة ملكي بتحسب سطور التكلفة، وسطرين في approve_invoice_posted بيضيفوهم للقيد.
-- التقييم: متوسط مرجّح — products.cost_price هو تقييم الافتتاح لكل صنف
--   (متحقق: sum(كمية الافتتاح × cost_price) = 9,192,600.00 = مدين 1140 في قيد الافتتاح بالحرف).
--
-- قاعدة «تكلفة صفر»: الصنف اللي مالهوش صف في product_stock بيُعتبر خدمة — مفيش له تكلفة مبيعة.
-- (البيانات الحالية: 80 صنف كلهم ليهم صف مخزون، فالمسار ده نظري لحد ما يتحل.)

create or replace function public.nz_invoice_cost_lines(_invoice_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_cost      numeric(15,2);
  v_tenant    uuid;
  v_number    text;
  v_stock_ln  int;
  v_service_ln int;
begin
  select i.tenant_id, i.invoice_number into v_tenant, v_number
    from public.invoices i where i.id = _invoice_id;

  if v_tenant is null then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb,
                              'stock_lines', 0, 'service_lines', 0);
  end if;

  -- بنود الأصناف المخزونية: الصنف اللي له صف في product_stock.
  select coalesce(sum(ii.quantity * coalesce(p.cost_price, 0)), 0)::numeric(15,2),
         count(*)
    into v_cost, v_stock_ln
    from public.invoice_items ii
    join public.products p on p.id = ii.product_id
   where ii.invoice_id = _invoice_id
     and ii.product_id is not null
     and exists (select 1 from public.product_stock s
                  where s.product_id = ii.product_id
                    and s.tenant_id = ii.tenant_id);

  -- بنود الخدمة: مالهاش صف مخزون — بتتسجل إيراد بلا تكلفة.
  select count(*)
    into v_service_ln
    from public.invoice_items ii
   where ii.invoice_id = _invoice_id
     and (ii.product_id is null
          or not exists (select 1 from public.product_stock s
                          where s.product_id = ii.product_id
                            and s.tenant_id = ii.tenant_id));

  if coalesce(v_cost, 0) <= 0 then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb,
                              'stock_lines', v_stock_ln, 'service_lines', v_service_ln);
  end if;

  return jsonb_build_object(
    'cost', v_cost,
    'stock_lines', v_stock_ln,
    'service_lines', v_service_ln,
    'lines', jsonb_build_array(
      jsonb_build_object('account_code', 'COGS',      'side', 'debit',
                         'amount', v_cost, 'memo', 'تكلفة مبيعة — ' || coalesce(v_number, _invoice_id::text)),
      jsonb_build_object('account_code', 'INVENTORY', 'side', 'credit',
                         'amount', v_cost, 'memo', 'مخزون خارج — ' || coalesce(v_number, _invoice_id::text))
    )
  );
end;
$function$;

comment on function public.nz_invoice_cost_lines(uuid) is
  'سطور تكلفة المبيعة لفاتورة: 5100 مدين / 1140 دائن بالمتوسط المرجّح. صفر للخدمات.';
