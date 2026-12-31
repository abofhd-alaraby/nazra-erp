#!/bin/bash
# اختبار سلوك الجسم المدموج لـapply_dn_stock_on_post (20270101050000).
# التشغيل: ./test_dn_stock_merge.sh <قاعدة-عليها-الحزمة-كاملة>
# كل سيناريو جوه معاملة + ROLLBACK. مفيش أثر على القاعدة.
set -u
DB=${1:?اسم القاعدة مطلوب}
P="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -tA -v ON_ERROR_STOP=0"
FAIL=0

echo "=== الجسم المدموج: apply_dn_stock_on_post ==="
MD5=$($P -c "select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='apply_dn_stock_on_post'")
echo "  md5 = $MD5"
if $P -c "select prosrc from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='apply_dn_stock_on_post'" | grep -q "NT001"; then
  echo "  ✔ فيه استثناء NT001 (فحص كفاية المستند من #83)"
else
  echo "  ✘ مفيش NT001 — الجسم مش المدموج"; FAIL=1
fi

# سيناريو: إذن بندين لنفس الصنف، مجموعهما أكبر من الرصيد ⇒ رفض بإجمالي المستند
echo
echo "=== أ) بندان لنفس الصنف مجموعهما أكبر من الرصيد ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare
  t uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); dn uuid := gen_random_uuid(); q int;
begin
  insert into public.tenants (id,name,slug) values (t,'اختبار','dnm-a-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'مخزن',true);
  insert into public.products (id,tenant_id,name,sku) values (p,t,'صنف','DNM-A');
  insert into public.customers (id,tenant_id,name) values (c,t,'عميل');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p,w,41);
  insert into public.delivery_notes (id,tenant_id,delivery_number,customer_id,warehouse_id,delivery_date,status)
    values (dn,t,'DNM-A-1',c,w,current_date,'draft');
  insert into public.delivery_note_items (tenant_id,delivery_id,product_id,ordered_qty,delivered_qty) values
    (t,dn,p,30,30),(t,dn,p,30,30);
  begin
    update public.delivery_notes set status='delivered' where id=dn;
    raise exception 'ما اترفضش — الرصيد 41 والطلب 60';
  exception when sqlstate 'NT001' then
    raise notice 'ATTRAPPE %', sqlerrm;
  end;
  select quantity into q from public.product_stock where product_id=p and warehouse_id=w;
  if q <> 41 then raise exception 'الرصيد اتغيّر رغم الرفض: %', q; end if;
end $$;
rollback;
SQL
)
if echo "$OUT" | grep -q "ATTRAPPE"; then
  echo "  ✔ اترفض: $(echo "$OUT" | grep ATTRAPPE | sed 's/ATTRAPPE //' | cut -c1-120)"
  echo "  ✔ الرصيد ما اتغيّرش (41)"
else
  echo "  ✘ ما اترفضش أو الرصيد اتغيّر"; echo "$OUT" | head -5; FAIL=1
fi

# سيناريو: بندان مجموعهما داخل الرصيد ⇒ نجاح وخصم مرة واحدة لكل بند
echo
echo "=== ب) بندان مجموعهما داخل الرصيد ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare
  t uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); dn uuid := gen_random_uuid(); q int; mv int; mvn int;
begin
  insert into public.tenants (id,name,slug) values (t,'اختبار','dnm-b-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'مخزن',true);
  insert into public.products (id,tenant_id,name,sku) values (p,t,'صنف','DNM-B');
  insert into public.customers (id,tenant_id,name) values (c,t,'عميل');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p,w,41);
  insert into public.delivery_notes (id,tenant_id,delivery_number,customer_id,warehouse_id,delivery_date,status)
    values (dn,t,'DNM-B-1',c,w,current_date,'draft');
  insert into public.delivery_note_items (tenant_id,delivery_id,product_id,ordered_qty,delivered_qty) values
    (t,dn,p,15,15),(t,dn,p,15,15);
  update public.delivery_notes set status='delivered' where id=dn;
  select quantity into q from public.product_stock where product_id=p and warehouse_id=w;
  select count(*), coalesce(sum(quantity),0) into mvn, mv from public.stock_movements where reference_id=dn;
  raise notice 'BALANCE % MOVES % SUM %', q, mvn, mv;
  if q <> 11 then raise exception 'الرصيد المتوقع 11 والموجود %', q; end if;
  if mv <> 30 then raise exception 'مجموع الحركات المتوقع 30 والموجود %', mv; end if;
end $$;
rollback;
SQL
)
if echo "$OUT" | grep -q "BALANCE 11 MOVES 2 SUM 30"; then
  echo "  ✔ الرصيد 41 ← 11 · حركتان مجموعهما 30"
else
  echo "  ✘ فشل"; echo "$OUT" | head -5; FAIL=1
fi

# سيناريو: الإذن على فاتورة حرّكت المخزون قبل كده ⇒ تخطّي DOC-01
echo
echo "=== ج) الإذن على فاتورة حرّكت المخزون بالفعل ⇒ تخطّي DOC-01 ==="
OUT=$($P 2>&1 <<'SQL'
begin;
do $$
declare
  t uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); dn uuid := gen_random_uuid(); inv uuid := gen_random_uuid();
  q int; mv int;
begin
  insert into public.tenants (id,name,slug) values (t,'اختبار','dnm-c-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'مخزن',true);
  insert into public.products (id,tenant_id,name,sku) values (p,t,'صنف','DNM-C');
  insert into public.customers (id,tenant_id,name) values (c,t,'عميل');
  insert into public.invoices (id,tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount)
    values (inv,t,'INV-DNM-C',c,current_date,'pending','pending',100,0,0,100);
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p,w,20);
  insert into public.stock_movements (tenant_id,product_id,from_warehouse_id,movement_type,quantity,reference_type,reference_id)
    values (t,p,w,'out',5,'invoice',inv);
  insert into public.delivery_notes (id,tenant_id,delivery_number,customer_id,warehouse_id,invoice_id,delivery_date,status)
    values (dn,t,'DNM-C-1',c,w,inv,current_date,'draft');
  insert into public.delivery_note_items (tenant_id,delivery_id,product_id,ordered_qty,delivered_qty) values (t,dn,p,3,3);
  update public.delivery_notes set status='delivered' where id=dn;
  select quantity into q from public.product_stock where product_id=p and warehouse_id=w;
  select count(*) into mv from public.stock_movements where reference_id=dn;
  raise notice 'SKIP balance=% dn_moves=%', q, mv;
  if q <> 20 then raise exception 'الرصيد اتخصم رغم التخطّي: %', q; end if;
  if mv <> 0 then raise exception 'اتكتبت % حركة للإذن رغم التخطّي', mv; end if;
end $$;
rollback;
SQL
)
if echo "$OUT" | grep -q "SKIP balance=20 dn_moves=0"; then
  echo "  ✔ الرصيد 20 ما اتغيّرش · صفر حركة للإذن (تخطّي DOC-01 اشتغل)"
else
  echo "  ✘ فشل"; echo "$OUT" | head -5; FAIL=1
fi

echo
[ "$FAIL" -eq 0 ] && echo "النتيجة: ٣/٣ ✔" || echo "النتيجة: فيه فشل ✘"
exit "$FAIL"
