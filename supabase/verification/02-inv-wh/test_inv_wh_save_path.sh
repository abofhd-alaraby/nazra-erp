#!/bin/bash
# INV-WH — رسالة الرفض من **مسار الحفظ الحقيقي**، مش من الـtrigger مباشرة.
# التشغيل: ./test_inv_wh_save_path.sh <قاعدة-عليها-الحزمة-كاملة>
#
# المسار اللي الشاشة بتستخدمه هو save_invoice_with_items(p_id, p_header, p_items).
# الاختبار بيناديها كده فعلاً، بجلسة مستخدم حقيقي من القاعدة (claims عبر
# PGOPTIONS) — عشان نتأكد إن المستخدم بيشوف الرسالة، مش إن الـtrigger بيرفض.
#
# كل الحالات جوه معاملة + ROLLBACK، على مستأجر موجود. مفيش أثر.
set -u
DB=${1:?اسم القاعدة مطلوب}
PG="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -tA -v ON_ERROR_STOP=0"
FAIL=0

ADMIN=$($PG -c "select ut.user_id from user_tenants ut join user_roles ur on ur.user_id=ut.user_id where ur.role::text in ('admin','accountant') and ut.is_default order by ut.user_id limit 1")
if [ -z "$ADMIN" ]; then echo "✘ مفيش مستخدم admin في القاعدة"; exit 1; fi
CLAIMS="{\"sub\":\"$ADMIN\",\"role\":\"authenticated\"}"

echo "=== INV-WH: مسار الحفظ الحقيقي (save_invoice_with_items) ==="
echo "  المستخدم: $ADMIN"

run_case () {  # $1=عنوان  $2=SQL  $3=الوسم المتوقع
  local out
  out=$(env "PGOPTIONS=-c request.jwt.claims=$CLAIMS" $PG 2>&1 <<SQL
$2
SQL
)
  if echo "$out" | grep -q "$3"; then
    echo "  ✔ $1"
    echo "$out" | grep "$3" | sed 's/^NOTICE:  //' | cut -c1-140 | sed 's/^/      /'
  else
    echo "  ✘ $1"; echo "$out" | head -8 | sed 's/^/      /'; FAIL=1
  fi
}

# ── ١) صفر مخازن نشطة ──
run_case "١) صفر مخزن نشط ⇒ INV_WH_NO_ACTIVE_WAREHOUSE" "
begin;
do \$\$
declare t uuid := public.get_current_tenant(); c uuid; p uuid; msg text;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  select id into p from public.products   where tenant_id=t limit 1;
  update public.warehouses set is_active=false where tenant_id=t;
  begin
    perform public.save_invoice_with_items(null,
      jsonb_build_object('customer_id',c,'total_amount',0,'status','draft','payment_method','credit'),
      jsonb_build_array(jsonb_build_object('product_id',p,'quantity',1,'unit_price',0)));
    raise exception 'SAVE_OPEN_NO_WH — الفاتورة اتحفظت بلا مخزن';
  exception when sqlstate '23514' then
    get stacked diagnostics msg = message_text;
    if msg not like 'INV_WH_NO_ACTIVE_WAREHOUSE%' then raise; end if;
    raise notice 'CASE1 %', msg;
  end;
end \$\$;
rollback;
" "CASE1 INV_WH_NO_ACTIVE_WAREHOUSE"

# ── ٢) أكتر من مخزن نشط ومفيش رصيد موجب ──
run_case "٢) مخزنان نشطان بلا رصيد ⇒ INV_WH_UNRESOLVED" "
begin;
do \$\$
declare t uuid := public.get_current_tenant(); c uuid; p uuid; msg text;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  select id into p from public.products   where tenant_id=t limit 1;
  update public.warehouses set is_active=false where tenant_id=t;
  insert into public.warehouses (tenant_id,name,is_active) values (t,'اختبار ١',true),(t,'اختبار ٢',true);
  begin
    perform public.save_invoice_with_items(null,
      jsonb_build_object('customer_id',c,'total_amount',0,'status','draft','payment_method','credit'),
      jsonb_build_array(jsonb_build_object('product_id',p,'quantity',1,'unit_price',0)));
    raise exception 'SAVE_OPEN_TWO — الفاتورة اتحفظت';
  exception when sqlstate '23514' then
    get stacked diagnostics msg = message_text;
    if msg not like 'INV_WH_UNRESOLVED%' then raise; end if;
    raise notice 'CASE2 %', msg;
  end;
end \$\$;
rollback;
" "CASE2 INV_WH_UNRESOLVED"

# ── ٣) تحكم موجب: مخزن نشط واحد ⇒ الحفظ ينجح والفاتورة تاخد المخزن ──
run_case "٣) مخزن نشط واحد ⇒ الحفظ ينجح والفاتورة تاخد المخزن" "
begin;
do \$\$
declare t uuid := public.get_current_tenant(); c uuid; p uuid; w uuid; inv uuid; wid uuid;
begin
  select id into c from public.customers where tenant_id=t limit 1;
  select id into p from public.products   where tenant_id=t limit 1;
  update public.warehouses set is_active=false where tenant_id=t;
  insert into public.warehouses (tenant_id,name,is_active) values (t,'الوحيد',true) returning id into w;
  inv := public.save_invoice_with_items(null,
    jsonb_build_object('customer_id',c,'total_amount',0,'status','draft','payment_method','credit'),
    jsonb_build_array(jsonb_build_object('product_id',p,'quantity',1,'unit_price',0)));
  select warehouse_id into wid from public.invoices where id=inv;
  if wid is null then raise exception 'الفاتورة اتحفظت بلا مخزن'; end if;
  if wid <> w then raise exception 'الفاتورة خدت % مش المخزن الوحيد %', wid, w; end if;
  raise notice 'CASE3 saved warehouse=%', wid;
end \$\$;
rollback;
" "CASE3 saved warehouse="

echo
[ "$FAIL" -eq 0 ] && echo "النتيجة: ٣/٣ ✔" || echo "النتيجة: ✘"
exit "$FAIL"
