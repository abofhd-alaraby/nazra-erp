-- INV-WH — الفاتورة لازم تعرف مخزنها.
--
-- المشكلة المقاسة: `invoices.warehouse_id` فاضي في **٢٢٨ من ٢٢٨** فاتورة
-- (الرقم من لقطة ٢٨ ديسمبر ١٢:١١ من قاعدة المنشورة — مش قراءة حية).
-- و`DOC-01` بيرفض يحرّك مخزون لفاتورة بلا مخزن، فمسار الفاتورة بلا إذن تسليم بيقف.
--
-- وسبب الفاضي: **مفيش مسار بيكتبه**. مسارين بيكتبوا `invoices` في الشجرة —
-- `save_invoice_with_items` و`convert_order_to_invoice` — والـINSERT في الاتنين
-- مفيهوش `warehouse_id` خالص.
--
-- **فخ لازم يتقال:** جوه `20261209142300_invoice_paid_amount_single_writer.sql` فيه
-- بلوك `v_wh` بيدوّر مخزن — بس ده جوه دالة إلغاء إشعار دائن تانية في نفس الملف،
-- مش جوه `save_invoice_with_items`. اللي يقرا الملف بسرعة هيفتكر الإصلاح موجود.
--
-- ليه trigger مش استبدال الدالتين: استبدال دالتين مش ملكي (~٤٠٠ سطر لوحدها) بيخلط
-- مسؤوليات في حزمة واحدة، وبيغطي المسارين اللي لقيناهم بس. الـtrigger بيغطي **كل**
-- مسار بيكتب `invoices`، بما فيهم اللي لسه ما لقيناهوش.
--
-- القاعدة (متفق عليها، ومبنية على قياس):
--   ١) المستخدم اختار مخزن  ⇒ اختياره هو اللي يتكتب.
--   ٢) مفيش اختيار ⇒ المخزن النشط اللي عليه **كمية** رصيد، الأكبر كمية، والفصل بالـid.
--   ٣) مفيش أي رصيد في الشركة ⇒ لو فيه مخزن نشط واحد بالظبط، هو الافتراضي.
--   ٤) أكتر من مخزن نشط ومفيش رصيد ⇒ **رفض** برسالة عربية واضحة. مفيش تخمين.
--
-- مقاس على لقطة ٢٨ ديسمبر: القاعدة بتختار «المخزن الرئيسي» في الشركتين بالإجماع
-- (٤٠ صف رصيد · ~٢,٩٧٠ كمية)، و«مخزن الفرع» فاضي تمامًا في الاتنين.
--
-- والترتيب: `INV-WH` **قبل** `DOC-01` — لأن `DOC-01` بيرفض الفاتورة بلا مخزن.

begin;

-- ١) المخزن الافتراضي للشركة — القاعدة في مكان واحد
create or replace function public.nz_default_warehouse(_tenant_id uuid)
returns uuid
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_wh    uuid;
  v_count int;
begin
  -- ٢) المخزن اللي عليه **كمية فعلية** — مش صفوف رصيد.
  --
  -- تصحيح ٢٠٢٦-١٢-٣١: القاعدة كانت بتعدّ الصفوف. صف رصيد ممكن يكون بكمية صفر،
  -- فمخزن فاضي تمامًا بصفوف صفرية كان بيتقدّم على مخزن فيه بضاعة. المعيار الكمية.
  select s.warehouse_id into v_wh
    from public.product_stock s
    join public.warehouses w on w.id = s.warehouse_id
   where w.tenant_id = _tenant_id and w.is_active = true
   group by s.warehouse_id
  having sum(s.quantity) > 0
   order by sum(s.quantity) desc, s.warehouse_id asc
   limit 1;
  if v_wh is not null then
    return v_wh;
  end if;

  -- ٣) مفيش رصيد: مخزن نشط واحد بالظبط ⇒ هو الافتراضي
  select count(*) into v_count
    from public.warehouses w
   where w.tenant_id = _tenant_id and w.is_active = true;
  if v_count = 1 then
    select w.id into v_wh from public.warehouses w
     where w.tenant_id = _tenant_id and w.is_active = true;
    return v_wh;
  end if;

  -- ٤) صفر مخازن أو أكتر من واحد بلا رصيد ⇒ مفيش افتراضي
  return null;
end;
$function$;

comment on function public.nz_default_warehouse(uuid) is
  'INV-WH: المخزن الافتراضي للشركة — الرصيد الأكتر، ثم المخزن النشط الوحيد، وإلا NULL (رفض).';

-- ٢) تعبئة warehouse_id عند الإدراج — كل مسار، مش مسارين
create or replace function public.nz_invoice_set_warehouse()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_wh uuid;
  v_n  int;
begin
  if new.warehouse_id is not null then
    return new;   -- ١) اختيار المستخدم هو اللي يتكتب
  end if;

  v_wh := public.nz_default_warehouse(new.tenant_id);
  if v_wh is null then
    -- رسالة بحسب السبب: «مفيش مخزن نشط» حاجة، و«أكتر من واحد ومفيش رصيد يميّزهم»
    -- حاجة تانية. الرسالة اللي بتقول للمستخدم سبب مش صحيح أسوأ من رسالة عامة.
    select count(*) into v_n
      from public.warehouses w
     where w.tenant_id = new.tenant_id and w.is_active = true;

    if coalesce(v_n, 0) = 0 then
      raise exception 'INV_WH_NO_ACTIVE_WAREHOUSE: مفيش مخزن نشط للشركة. فعّل مخزن أو حدّد المخزن على الفاتورة. (الشركة %)', new.tenant_id
        using errcode = 'check_violation';
    end if;

    raise exception 'INV_WH_UNRESOLVED: حدّد المخزن على الفاتورة — فيه أكتر من مخزن نشط ومفيش واحد فيهم رصيد موجب يميّزهم. (الشركة %)', new.tenant_id
      using errcode = 'check_violation';
  end if;

  new.warehouse_id := v_wh;
  return new;
end;
$function$;

drop trigger if exists trg_nz_invoice_set_warehouse on public.invoices;
create trigger trg_nz_invoice_set_warehouse
  before insert on public.invoices
  for each row execute function public.nz_invoice_set_warehouse();

-- ٣) عكس حركة المخزون عند الإلغاء — البضاعة ترجع لمخزن الفاتورة نفسها.
--
-- المشكلة: الإلغاء بيعكس القيد المحاسبي ومابيعكسش حركة المخزون، فالبضاعة تفضل
-- مخصومة بعد ما الفاتورة بقت ملغية.
--
-- القاعدة: البضاعة ترجع لنفس المخزن اللي خرجت منه. الملغي مش تحويل — الملغي إلغاء.
-- المخزن من حركة الخروج نفسها (`from_warehouse_id`)، ولو الحركة مش موجودة مفيش حاجة تتعكس.
-- ولو الفاتورة `warehouse_id` فيها NULL والحركة موجودة ⇒ رفض برسالة عربية واضحة.
--
-- trigger مش استبدال `void_invoice`: بيغطي أي مسار بيحوّل الفاتورة لـcancelled،
-- مش `void_invoice` بس.
create or replace function public.nz_invoice_reverse_stock()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  _m   record;
  _n   int := 0;
begin
  if not (coalesce(old.status::text,'') <> 'cancelled' and new.status::text = 'cancelled') then
    return new;
  end if;

  -- مفيش حركة خروج للفاتورة ⇒ مفيش حاجة تتعكس
  if not exists (select 1 from public.stock_movements s
                  where s.reference_type = 'invoice' and s.reference_id = new.id) then
    raise notice 'INV-WH: الفاتورة % مالهاش حركة مخزون — مفيش عكس', new.invoice_number;
    return new;
  end if;

  -- عكس واحد بس لكل فاتورة
  if exists (select 1 from public.stock_movements s
              where s.reference_type = 'invoice_void' and s.reference_id = new.id) then
    raise notice 'INV-WH: عكس المخزون اتعمل قبل كده للفاتورة %', new.invoice_number;
    return new;
  end if;

  if new.warehouse_id is null then
    raise exception 'INV_WH_VOID_NO_WAREHOUSE: الفاتورة % عليها حركة مخزون ومالهاش مخزن — مينفعش نعكس لمخزن مخمّن.', new.invoice_number
      using errcode = 'check_violation';
  end if;

  for _m in select s.product_id, s.variant_id, s.quantity, s.from_warehouse_id
              from public.stock_movements s
             where s.reference_type = 'invoice' and s.reference_id = new.id
               and s.movement_type = 'out'
  loop
    -- رجّع الكمية لنفس المخزن اللي خرجت منه
    insert into public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    values (new.tenant_id, _m.product_id, _m.variant_id, _m.from_warehouse_id, 0, now())
    on conflict (product_id, coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    do nothing;

    update public.product_stock
       set quantity = quantity + _m.quantity, updated_at = now()
     where product_id = _m.product_id
       and coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = coalesce(_m.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
       and warehouse_id = _m.from_warehouse_id;

    insert into public.stock_movements
      (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity,
       reference_type, reference_id, notes, created_by)
    values
      (new.tenant_id, _m.product_id, _m.variant_id, _m.from_warehouse_id, 'in', _m.quantity,
       'invoice_void', new.id, 'INV-WH: عكس إلغاء ' || coalesce(new.invoice_number, new.id::text), auth.uid());

    _n := _n + 1;
  end loop;

  raise notice 'INV-WH: عكس % صنف للفاتورة % — رجعت لمخزن %', _n, new.invoice_number, new.warehouse_id;
  return new;
end;
$function$;

drop trigger if exists trg_nz_invoice_reverse_stock on public.invoices;
create trigger trg_nz_invoice_reverse_stock
  after update on public.invoices
  for each row execute function public.nz_invoice_reverse_stock();

commit;
