#!/bin/bash
# TENANT-ISO — عزل المستأجر على مسار الفاتورة (nz_invoice_move_stock).
# التشغيل: ./test_invoice_tenant_isolation.sh <قاعدة-عليها-الحزمة-كاملة>
#
# nz_invoice_move_stock مش دالة ميتة: بتناديها approve_invoice_posted
# (20270101030000_doc01_full.sql سطر 280). الاختبار بيناديها مباشرة عشان
# يختبر الفحص نفسه من غير ما يزوّر جلسة صلاحيات ومستأجر؛ مسار الاعتماد
# الكامل بيتحقق منه في مكان تاني.
#
# الاختبار بيقول «لازم يترفض»، وبيفشل لو الإصلاح اتشال.
set -u
DB=${1:?اسم القاعدة مطلوب}
P="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -tA -v ON_ERROR_STOP=0"
FAIL=0

echo "=== TENANT-ISO: مسار الفاتورة ==="

# ─────────────────────────────────────────────────────────────
# ١) صنف من شركة تانية على فاتورة ⇒ رفض، والرصيد ما بيتغيّرش
# ─────────────────────────────────────────────────────────────
echo; echo "=== ١) فاتورة بصنف من شركة تانية ⇒ رفض ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare ta uuid := gen_random_uuid(); tb uuid := gen_random_uuid();
  wa uuid := gen_random_uuid(); pb uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); inv uuid := gen_random_uuid(); q int; q0 int;
begin
  insert into public.tenants (id,name,slug) values (ta,'أ','ia-'||left(ta::text,8)), (tb,'ب','ib-'||left(tb::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (wa,ta,'مخزن أ',true);
  insert into public.products (id,tenant_id,name,sku) values (pb,tb,'صنف ب','INVP-X');
  insert into public.customers (id,tenant_id,name) values (c,ta,'عميل');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (ta,pb,wa,5);
  insert into public.invoices (id,tenant_id,invoice_number,customer_id,warehouse_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount)
    values (inv,ta,'INVP-X-1',c,wa,current_date,'pending','pending',100,0,0,100);
  insert into public.invoice_items (tenant_id,invoice_id,product_id,quantity,unit_price,total_price,discount_percentage)
    values (ta,inv,pb,1,100,100,0);

  select quantity into q0 from public.product_stock where product_id=pb and warehouse_id=wa;
  begin
    perform public.nz_invoice_move_stock(inv);
    raise exception 'INV_OPEN — الفاتورة حرّكت مخزون شركة تانية';
  exception when sqlstate '42501' then
    if sqlerrm not like 'TENANT_MISMATCH%' then raise; end if;
    raise notice 'INV_REJECTED';
  end;
  select quantity into q from public.product_stock where product_id=pb and warehouse_id=wa;
  if q <> q0 then raise exception 'الرصيد اتغيّر رغم الرفض: % ← %', q0, q; end if;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "INV_REJECTED" \
  && echo "  ✔ اترفض بـTENANT_MISMATCH (42501) والرصيد ثابت على ٥" \
  || { echo "  ✘ ما اترفضش أو الرصيد اتغيّر"; echo "$OUT" | head -6; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# ٢) مخزن من شركة تانية على فاتورة ⇒ رفض
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٢) فاتورة بمخزن من شركة تانية ⇒ رفض ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare ta uuid := gen_random_uuid(); tb uuid := gen_random_uuid();
  wb uuid := gen_random_uuid(); pa uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); inv uuid := gen_random_uuid();
begin
  insert into public.tenants (id,name,slug) values (ta,'أ','ia2-'||left(ta::text,8)), (tb,'ب','ib2-'||left(tb::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (wb,tb,'مخزن ب',true);
  insert into public.products (id,tenant_id,name,sku) values (pa,ta,'صنف أ','INVP2-A');
  insert into public.customers (id,tenant_id,name) values (c,ta,'عميل');
  insert into public.invoices (id,tenant_id,invoice_number,customer_id,warehouse_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount)
    values (inv,ta,'INVP2-1',c,wb,current_date,'pending','pending',100,0,0,100);
  insert into public.invoice_items (tenant_id,invoice_id,product_id,quantity,unit_price,total_price,discount_percentage)
    values (ta,inv,pa,1,100,100,0);
  begin
    perform public.nz_invoice_move_stock(inv);
    raise exception 'WH_OPEN — الفاتورة خصمت من مخزن شركة تانية';
  exception when sqlstate '42501' then
    if sqlerrm not like 'TENANT_MISMATCH%' then raise; end if;
    raise notice 'WH_REJECTED';
  end;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "WH_REJECTED" \
  && echo "  ✔ اترفض بـTENANT_MISMATCH (42501)" \
  || { echo "  ✘ ما اترفضش"; echo "$OUT" | head -6; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# ٣) تحكم موجب — مستأجر متسق لازم يعدّي والرصيد يتحرك
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٣) تحكم موجب — مستأجر متسق ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare t uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); inv uuid := gen_random_uuid(); q int; r jsonb;
begin
  insert into public.tenants (id,name,slug) values (t,'شركة واحدة','ip-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'مخزن',true);
  insert into public.products (id,tenant_id,name,sku) values (p,t,'صنف','INVP3');
  insert into public.customers (id,tenant_id,name) values (c,t,'عميل');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p,w,5);
  insert into public.invoices (id,tenant_id,invoice_number,customer_id,warehouse_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount)
    values (inv,t,'INVP3-1',c,w,current_date,'pending','pending',100,0,0,100);
  insert into public.invoice_items (tenant_id,invoice_id,product_id,quantity,unit_price,total_price,discount_percentage)
    values (t,inv,p,1,100,100,0);
  r := public.nz_invoice_move_stock(inv);
  select quantity into q from public.product_stock where product_id=p and warehouse_id=w;
  raise notice 'INV_POSITIVE moved=% balance=%', r->>'moved', q;
  if (r->>'moved') <> '1' then raise exception 'moved المتوقع 1 والموجود %', r->>'moved'; end if;
  if q <> 4 then raise exception 'الرصيد المتوقع 4 والموجود %', q; end if;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "INV_POSITIVE moved=1 balance=4" \
  && echo "  ✔ الفاتورة حرّكت المخزون ٥ ← 4 وmoved=1" \
  || { echo "  ✘ المسار السليم اتأثر"; echo "$OUT" | head -6; FAIL=1; }

echo
[ "$FAIL" -eq 0 ] && echo "النتيجة: ٣/٣ ✔" || echo "النتيجة: ✘"
exit "$FAIL"
