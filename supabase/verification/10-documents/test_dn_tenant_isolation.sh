#!/bin/bash
# TENANT-ISO — عزل المستأجر في مسار المخزون.
# التشغيل: ./test_dn_tenant_isolation.sh <قاعدة-عليها-الحزمة-كاملة>
#
# الاختبار بيقول «لازم يترفض». لو الإصلاح اتشال، بيرجع فشل.
# كل سيناريو جوه معاملة + ROLLBACK.
set -u
DB=${1:?اسم القاعدة مطلوب}
P="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -tA -v ON_ERROR_STOP=0"
FAIL=0

echo "=== TENANT-ISO: عزل المستأجر في مسار المخزون ==="

# ─────────────────────────────────────────────────────────────
# ١) البوابة: set_dn_item_tenant
#    بند في مستند شركة، وصنفه تابع لشركة تانية ⇒ لازم يترفض عند الإدخال.
# ─────────────────────────────────────────────────────────────
echo
echo "=== ١) البوابة — بند مستنده في شركة وصنفه في شركة تانية ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare
  ta uuid := gen_random_uuid(); tb uuid := gen_random_uuid();
  wa uuid := gen_random_uuid(); pb uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); dn uuid := gen_random_uuid();
begin
  insert into public.tenants (id,name,slug) values
    (ta,'شركة أ','iso-a-'||left(ta::text,8)), (tb,'شركة ب','iso-b-'||left(tb::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (wa,ta,'مخزن أ',true);
  insert into public.products (id,tenant_id,name,sku) values (pb,tb,'صنف ب','ISO-B');
  insert into public.customers (id,tenant_id,name) values (c,ta,'عميل أ');
  insert into public.delivery_notes (id,tenant_id,delivery_number,customer_id,warehouse_id,delivery_date,status)
    values (dn,ta,'ISO-1',c,wa,current_date,'draft');

  begin
    insert into public.delivery_note_items (tenant_id,delivery_id,product_id,ordered_qty,delivered_qty)
      values (ta,dn,pb,1,1);
    raise exception 'GATE_OPEN — البند اتقبل';
  exception when sqlstate '42501' then
    if sqlerrm not like 'TENANT_MISMATCH_PRODUCT%' then raise; end if;
    raise notice 'GATE_REJECTED';
  end;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "GATE_REJECTED" \
  && echo "  ✔ البند اترفض بـTENANT_MISMATCH_PRODUCT (42501)" \
  || { echo "  ✘ البند اتقبل أو الرفض بكود تاني"; echo "$OUT" | head -6; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# ٢) دفاع في العمق: apply_dn_stock_on_post
#    بنعطّل بوابة البند جوه المعاملة، فالبند بيدخل، وبنرحّل — لازم يترفض من
#    فحص الدالة. ده بيثبت إن الطبقة التانية شغالة لوحدها.
# ─────────────────────────────────────────────────────────────
echo
echo "=== ٢) دفاع في العمق — تعطيل بوابة البند جوه المعاملة ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare
  ta uuid := gen_random_uuid(); tb uuid := gen_random_uuid();
  wa uuid := gen_random_uuid(); pb uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); dn uuid := gen_random_uuid();
begin
  insert into public.tenants (id,name,slug) values
    (ta,'شركة أ','iso2-a-'||left(ta::text,8)), (tb,'شركة ب','iso2-b-'||left(tb::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (wa,ta,'مخزن أ',true);
  insert into public.products (id,tenant_id,name,sku) values (pb,tb,'صنف ب','ISO2-B');
  insert into public.customers (id,tenant_id,name) values (c,ta,'عميل أ');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (ta,pb,wa,5);
  insert into public.delivery_notes (id,tenant_id,delivery_number,customer_id,warehouse_id,delivery_date,status)
    values (dn,ta,'ISO-2',c,wa,current_date,'draft');

  alter table public.delivery_note_items disable trigger trg_dni_tenant;
  insert into public.delivery_note_items (tenant_id,delivery_id,product_id,ordered_qty,delivered_qty)
    values (ta,dn,pb,1,1);

  begin
    update public.delivery_notes set status='delivered' where id=dn;
    raise exception 'DEPTH_OPEN — الترحيل نجح رغم إن الصنف من شركة تانية';
  exception when sqlstate '42501' then
    if sqlerrm not like 'TENANT_MISMATCH%' then raise; end if;
    raise notice 'DEPTH_REJECTED';
  end;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "DEPTH_REJECTED" \
  && echo "  ✔ الترحيل اترفض من فحص الدالة نفسها، مش من بوابة البند" \
  || { echo "  ✘ الترحيل نجح أو الرفض من طبقة تانية"; echo "$OUT" | head -8; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# ٣) تحكم موجب: نفس المسار بمستأجر متسق لازم ينجح.
#    من غيره، الاختبار بيعدّي لو الفحص بيرفض كل حاجة.
# ─────────────────────────────────────────────────────────────
echo
echo "=== ٣) تحكم موجب — مستأجر متسق لازم ينجح ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare
  t uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); dn uuid := gen_random_uuid(); q int;
begin
  insert into public.tenants (id,name,slug) values (t,'شركة واحدة','iso3-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'مخزن',true);
  insert into public.products (id,tenant_id,name,sku) values (p,t,'صنف','ISO3-P');
  insert into public.customers (id,tenant_id,name) values (c,t,'عميل');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p,w,5);
  insert into public.delivery_notes (id,tenant_id,delivery_number,customer_id,warehouse_id,delivery_date,status)
    values (dn,t,'ISO-3',c,w,current_date,'draft');
  insert into public.delivery_note_items (tenant_id,delivery_id,product_id,ordered_qty,delivered_qty)
    values (t,dn,p,2,2);
  update public.delivery_notes set status='delivered' where id=dn;
  select quantity into q from public.product_stock where product_id=p and warehouse_id=w;
  raise notice 'POSITIVE_OK balance=%', q;
  if q <> 3 then raise exception 'الرصيد المتوقع 3 والموجود %', q; end if;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "POSITIVE_OK balance=3" \
  && echo "  ✔ الرصيد ٥ ← 3 (الفحص مش بيرفض كل حاجة)" \
  || { echo "  ✘ المسار السليم اتأثر"; echo "$OUT" | head -6; FAIL=1; }

echo
[ "$FAIL" -eq 0 ] && echo "النتيجة: ٣/٣ ✔" || echo "النتيجة: ✘"
exit "$FAIL"
