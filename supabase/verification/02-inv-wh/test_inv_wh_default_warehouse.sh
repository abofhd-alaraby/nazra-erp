#!/bin/bash
# INV-WH — اختبار قاعدة المخزن الافتراضي: هل بتختار بالكمية ولا بعدد الصفوف؟
#
# التشغيل:  ./test_inv_wh_default_warehouse.sh [اسم-قاعدة-فيها-INV-WH]
# الافتراضي: t_invwh — لازم تكون قاعدة عليها 20270101015000_inv_wh.sql.
#
# الاختبار بيشتغل جوه معاملة وبيرجع بـROLLBACK، فما بيسيبش أي صف.
# (حارس تكافؤ الرصيد مؤجل وبيتطلق عند COMMIT، فالـROLLBACK ما بيوصلهوش.)
set -u
DB=${1:-t_invwh}
PSQL="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -v ON_ERROR_STOP=1"
FAIL=0

run () { $PSQL -tA <<SQL
$1
SQL
}

echo "=== INV-WH: قاعدة المخزن الافتراضي ==="
echo

# ─────────────────────────────────────────────────────────────
# السيناريو أ — الحالة اللي بتفرّق بين القاعدتين
#   WA: ٣ صفوف رصيد بمجموع ٣        (صفوف أكتر · كمية أقل)
#   WB: صف واحد بكمية ٥٠            (صفوف أقل · كمية أكبر)
#   القاعدة القديمة (count(*) desc) ⇒ WA
#   القاعدة الجديدة (sum desc)      ⇒ WB
# ─────────────────────────────────────────────────────────────
OUT=$($PSQL -tA <<'SQL'
begin;
do $$
declare
  t   uuid := gen_random_uuid();
  wa  uuid := gen_random_uuid();
  wb  uuid := gen_random_uuid();
  p1  uuid := gen_random_uuid();
  p2  uuid := gen_random_uuid();
  p3  uuid := gen_random_uuid();
  p4  uuid := gen_random_uuid();
  v_old uuid;
  v_new uuid;
begin
  insert into public.tenants (id, name, slug) values (t, 'اختبار INV-WH أ', 'invwh-a-'||left(t::text,8));
  insert into public.warehouses (id, tenant_id, name, is_active) values
    (wa, t, 'مخزن أ — صفوف كتير', true),
    (wb, t, 'مخزن ب — كمية كبيرة', true);
  insert into public.products (id, tenant_id, name, sku) values
    (p1, t, 'صنف أ١', 'INVWH-A1'), (p2, t, 'صنف أ٢', 'INVWH-A2'),
    (p3, t, 'صنف أ٣', 'INVWH-A3'), (p4, t, 'صنف أ٤', 'INVWH-A4');

  -- صف الرصيد = (صنف × مخزن)، فالصفوف المتعددة لازم تكون أصناف مختلفة
  insert into public.product_stock (tenant_id, product_id, warehouse_id, quantity) values
    (t, p1, wa, 1), (t, p2, wa, 1), (t, p3, wa, 1),
    (t, p4, wb, 50);

  -- القاعدة القديمة، حرفيًا: order by count(*) desc
  select s.warehouse_id into v_old
    from public.product_stock s
    join public.warehouses w on w.id = s.warehouse_id
   where w.tenant_id = t and w.is_active = true
   group by s.warehouse_id
   order by count(*) desc, s.warehouse_id asc
   limit 1;

  v_new := public.nz_default_warehouse(t);

  raise notice 'أ · القديمة=% · الجديدة=%', (case when v_old=wa then 'WA' else 'WB' end), (case when v_new=wa then 'WA' else 'WB' end);

  if v_old <> wa then raise exception 'السيناريو أ ما بيفرّقش: القاعدة القديمة رجّعت % مش WA', v_old; end if;
  -- الغياب الأول: لو رجّع NULL، المقارنة اللي بعدها مش دليل على حاجة.
  if v_new is null then raise exception 'فشل أ: الدالة رجّعت NULL — المتوقع WB'; end if;
  if v_new <> wb then raise exception 'فشل أ: المتوقع WB (٥٠ وحدة) والمرجّع %', v_new; end if;
end $$;
rollback;
SQL
) && echo "  ✔ أ) صفوف أكتر/كمية أقل ضد صفوف أقل/كمية أكبر — الجديدة اختارت صاحب الكمية (WB)، والقديمة كانت هتختار صاحب الصفوف (WA)" || { echo "  ✘ أ) فشل"; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# السيناريو ب — الحالة اللي وصفناها: مخزن فاضي بصفوف صفرية
#   WC: ٤ صفوف كلها بكمية ٠        (صفوف كتير · صفر بضاعة)
#   WD: صف واحد بكمية ٥
#   القديمة ⇒ WC (مخزن فاضي) · الجديدة ⇒ WD
# ─────────────────────────────────────────────────────────────
OUT=$($PSQL -tA <<'SQL'
begin;
do $$
declare
  t   uuid := gen_random_uuid();
  wc  uuid := gen_random_uuid();
  wd  uuid := gen_random_uuid();
  p1  uuid := gen_random_uuid();
  p2  uuid := gen_random_uuid();
  p3  uuid := gen_random_uuid();
  p4  uuid := gen_random_uuid();
  p5  uuid := gen_random_uuid();
  v_old uuid;
  v_new uuid;
begin
  insert into public.tenants (id, name, slug) values (t, 'اختبار INV-WH ب', 'invwh-b-'||left(t::text,8));
  insert into public.warehouses (id, tenant_id, name, is_active) values
    (wc, t, 'مخزن ج — صفوف صفرية', true),
    (wd, t, 'مخزن د — فيه بضاعة', true);
  insert into public.products (id, tenant_id, name, sku) values
    (p1, t, 'صنف ب١', 'INVWH-B1'), (p2, t, 'صنف ب٢', 'INVWH-B2'),
    (p3, t, 'صنف ب٣', 'INVWH-B3'), (p4, t, 'صنف ب٤', 'INVWH-B4'),
    (p5, t, 'صنف ب٥', 'INVWH-B5');

  insert into public.product_stock (tenant_id, product_id, warehouse_id, quantity) values
    (t, p1, wc, 0), (t, p2, wc, 0), (t, p3, wc, 0), (t, p4, wc, 0),
    (t, p5, wd, 5);

  select s.warehouse_id into v_old
    from public.product_stock s
    join public.warehouses w on w.id = s.warehouse_id
   where w.tenant_id = t and w.is_active = true
   group by s.warehouse_id
   order by count(*) desc, s.warehouse_id asc
   limit 1;

  v_new := public.nz_default_warehouse(t);

  raise notice 'ب · القديمة=% · الجديدة=%', (case when v_old=wc then 'WC' else 'WD' end), (case when v_new=wc then 'WC' else 'WD' end);

  if v_old <> wc then raise exception 'السيناريو ب ما بيفرّقش: القديمة رجّعت % مش WC', v_old; end if;
  -- الغياب الأول برضه.
  if v_new is null then raise exception 'فشل ب: الدالة رجّعت NULL — المتوقع WD'; end if;
  if v_new <> wd then raise exception 'فشل ب: المتوقع WD (٥ وحدات) والمرجّع %', v_new; end if;
end $$;
rollback;
SQL
) && echo "  ✔ ب) مخزن فاضي بـ٤ صفوف صفرية ضد مخزن فيه ٥ — الجديدة ما اختارتش الفاضي، والقديمة كانت هتختاره" || { echo "  ✘ ب) فشل"; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# السيناريو ج — لا رصيد خالص: مخزن نشط واحد ⇒ هو الافتراضي
# ─────────────────────────────────────────────────────────────
OUT=$($PSQL -tA <<'SQL'
begin;
do $$
declare
  t uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  v uuid;
begin
  insert into public.tenants (id, name, slug) values (t, 'اختبار INV-WH ج', 'invwh-c-'||left(t::text,8));
  insert into public.warehouses (id, tenant_id, name, is_active) values (w, t, 'المخزن الوحيد', true);
  v := public.nz_default_warehouse(t);
  if v is null then raise exception 'فشل ج: الدالة رجّعت NULL — المتوقع المخزن الوحيد'; end if;
  if v is distinct from w then raise exception 'فشل ج: المتوقع المخزن الوحيد والمرجّع %', v; end if;
end $$;
rollback;
SQL
) && echo "  ✔ ج) مفيش رصيد ومخزن نشط واحد ⇒ هو الافتراضي" || { echo "  ✘ ج) فشل"; FAIL=1; }

# ─────────────────────────────────────────────────────────────
# السيناريو د — لا رصيد وأكتر من مخزن نشط ⇒ NULL (رفض، مفيش تخمين)
# ─────────────────────────────────────────────────────────────
OUT=$($PSQL -tA <<'SQL'
begin;
do $$
declare
  t uuid := gen_random_uuid();
  v uuid;
begin
  insert into public.tenants (id, name, slug) values (t, 'اختبار INV-WH د', 'invwh-d-'||left(t::text,8));
  insert into public.warehouses (id, tenant_id, name, is_active) values
    (gen_random_uuid(), t, 'مخزن ١', true),
    (gen_random_uuid(), t, 'مخزن ٢', true);
  v := public.nz_default_warehouse(t);
  if v is not null then raise exception 'فشل د: المتوقع NULL والمرجّع %', v; end if;
end $$;
rollback;
SQL
) && echo "  ✔ د) مفيش رصيد وأكتر من مخزن نشط ⇒ NULL (يترجم لرفض INV_WH_UNRESOLVED)" || { echo "  ✘ د) فشل"; FAIL=1; }

echo
if [ "$FAIL" -eq 0 ]; then echo "النتيجة: ٤/٤ ✔"; else echo "النتيجة: فيه فشل ✘"; fi
exit "$FAIL"
