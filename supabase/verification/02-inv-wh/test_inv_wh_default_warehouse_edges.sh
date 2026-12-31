#!/bin/bash
# INV-WH — حواف قاعدة المخزن الافتراضي.
# التشغيل: ./test_inv_wh_default_warehouse_edges.sh <قاعدة-عليها-INV-WH>
#
# الاختبارات هنا **تغطية حواف**، مش اختبار تغيير القاعدة. التغيير نفسه
# (الصفوف ← الكمية) في test_inv_wh_default_warehouse.sh سيناريو (أ) و(ب)،
# وهما تمييزيان بالتصميم: بيحسبوا القاعدة القديمة للمقارنة جوه نفس المعاملة،
# وما بيدّعوش إن الترحيل القديم اتشغّل.
#
# **الضرر اللي بيمنعه التغيير:** الاختيار الغلط **مش** بيسيب رصيدًا سالبًا —
# nz_stock_guard بيرفض المعاملة كلها. الضرر إن الترحيل بيفشل في مكان مش مفهوم،
# لأن الفاتورة اتعلّقت بمخزن فاضي والخصم بيقع على مخزن تاني.
set -u
DB=${1:?اسم القاعدة مطلوب}
PSQL_BASE="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $DB -X -q -tA -v ON_ERROR_STOP=0"
FAIL=0
ok () { echo "  ✔ $1"; }
bad () { echo "  ✘ $1"; FAIL=1; }

echo "=== INV-WH: حواف المخزن الافتراضي ==="

# ─────────────────────────────────────────────────────────────
# ١) كل المخازن مجموعها صفر، وفيها صفوف صفرية فعلية، وأكتر من مخزن نشط ⇒ NULL
# ─────────────────────────────────────────────────────────────
echo; echo "=== ١) كل المخازن صفرية + أكتر من مخزن نشط ⇒ NULL ==="
OUT=$($PSQL_BASE 2>&1 <<'SQL'
begin;
do $$
declare t uuid := gen_random_uuid(); w1 uuid := gen_random_uuid(); w2 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); v uuid;
begin
  insert into public.tenants (id,name,slug) values (t,'حواف ١','e1-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values
    (w1,t,'مخزن ١',true), (w2,t,'مخزن ٢',true);
  insert into public.products (id,tenant_id,name,sku) values
    (p1,t,'ص١','E1-1'),(p2,t,'ص٢','E1-2'),(p3,t,'ص٣','E1-3');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values
    (t,p1,w1,0),(t,p2,w1,0),(t,p3,w1,0),(t,p1,w2,0);
  v := public.nz_default_warehouse(t);
  if v is not null then raise exception 'اختار مخزن بمجموع صفر: %', v; end if;
  raise notice 'E1_OK';
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q E1_OK && ok "مفيش اختيار عشوائي لمجرد وجود صفوف" || { bad "فشل ١"; echo "$OUT" | head -5; }

# ─────────────────────────────────────────────────────────────
# ٢) مخزن نشط واحد وكل صفوفه كمية صفر ⇒ **بترجّعه**، مش NULL
#    **مش حالة تمييزية**، وده مقاس: القاعدة الجديدة بترجّع المخزن من فرع
#    «مخزن نشط واحد بالظبط» (البند ٣ في الرأس)، مش من فرع الكمية. فالقديمة
#    والجديدة بيختاروا نفس المخزن. اللي بيفرّق فعلًا هو وجود مخزن تاني:
#    سيناريو (١) فوق (أكتر من مخزن نشط ⇒ NULL) وسيناريو (ب) في السكربت
#    الأساسي (مخزن صفري ضد مخزن فيه بضاعة).
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٢) مخزن نشط واحد وكل صفوفه صفر ⇒ يرجّعه (فرع المخزن الواحد) ==="
OUT=$($PSQL_BASE 2>&1 <<'SQL'
begin;
do $$
declare t uuid := gen_random_uuid(); w uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); v uuid; v_old uuid;
begin
  insert into public.tenants (id,name,slug) values (t,'حواف ٢','e2-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'المخزن الوحيد',true);
  insert into public.products (id,tenant_id,name,sku) values (p1,t,'ص١','E2-1'),(p2,t,'ص٢','E2-2');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p1,w,0),(t,p2,w,0);

  select s.warehouse_id into v_old from public.product_stock s
    join public.warehouses w2 on w2.id=s.warehouse_id
   where w2.tenant_id=t and w2.is_active
   group by s.warehouse_id order by count(*) desc, s.warehouse_id asc limit 1;

  v := public.nz_default_warehouse(t);
  if v_old is distinct from w then raise exception 'القديمة رجّعت % مش المخزن الوحيد', v_old; end if;
  if v is null then raise exception 'رجّع NULL مع إن فيه مخزن نشط واحد — فرع البند ٣ ما اشتغلش'; end if;
  if v <> w then raise exception 'رجّع % مش المخزن الوحيد', v; end if;
  raise notice 'E2_OK';
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q E2_OK && ok "رجّعه من فرع «مخزن نشط واحد» — والقاعدتان متفقان هنا، فالحالة مش تمييزية" || { bad "فشل ٢"; echo "$OUT" | head -5; }

# ─────────────────────────────────────────────────────────────
# ٣) مخزن غير نشط بأعلى رصيد ⇒ لازم يتستبعد
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٣) مخزن غير نشط بأعلى رصيد ⇒ يتستبعد ==="
OUT=$($PSQL_BASE 2>&1 <<'SQL'
begin;
do $$
declare t uuid := gen_random_uuid(); wa uuid := gen_random_uuid(); wi uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); v uuid;
begin
  insert into public.tenants (id,name,slug) values (t,'حواف ٣','e3-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values
    (wa,t,'نشط',true), (wi,t,'مقفول',false);
  insert into public.products (id,tenant_id,name,sku) values (p1,t,'ص١','E3-1'),(p2,t,'ص٢','E3-2');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values
    (t,p1,wa,3), (t,p2,wi,500);
  v := public.nz_default_warehouse(t);
  if v is null then raise exception 'رجّع NULL مع وجود مخزن نشط عليه رصيد'; end if;
  if v <> wa then raise exception 'اختار المخزن المقفول (%)', v; end if;
  raise notice 'E3_OK';
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q E3_OK && ok "المقفول رصيده ٥٠٠ واتستبعد · النشط رصيده ٣ واتاختار" || { bad "فشل ٣"; echo "$OUT" | head -5; }

# ─────────────────────────────────────────────────────────────
# ٤) عزل الاختيار بين شركتين — كل واحدة تاخد مخزنها
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٤) شركتان، كل واحدة تاخد مخزنها ==="
OUT=$($PSQL_BASE 2>&1 <<'SQL'
begin;
do $$
declare ta uuid := gen_random_uuid(); tb uuid := gen_random_uuid();
  wa uuid := gen_random_uuid(); wb uuid := gen_random_uuid();
  pa uuid := gen_random_uuid(); pb uuid := gen_random_uuid(); va uuid; vb uuid;
begin
  insert into public.tenants (id,name,slug) values
    (ta,'شركة أ','e4a-'||left(ta::text,8)), (tb,'شركة ب','e4b-'||left(tb::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values
    (wa,ta,'مخزن أ',true), (wb,tb,'مخزن ب',true);
  insert into public.products (id,tenant_id,name,sku) values (pa,ta,'ص أ','E4-A'),(pb,tb,'ص ب','E4-B');
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values
    (ta,pa,wa,7), (tb,pb,wb,900);
  va := public.nz_default_warehouse(ta);
  vb := public.nz_default_warehouse(tb);
  if va is null or vb is null then raise exception 'واحدة منهم رجّعت NULL: % / %', va, vb; end if;
  if va <> wa then raise exception 'شركة أ خدت % مش مخزنها', va; end if;
  if vb <> wb then raise exception 'شركة ب خدت % مش مخزنها', vb; end if;
  raise notice 'E4_OK';
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q E4_OK && ok "كل شركة خدت مخزنها — رصيد ب ٩٠٠ مش مؤثر على أ" || { bad "فشل ٤"; echo "$OUT" | head -5; }

# ─────────────────────────────────────────────────────────────
# ٥) الرفض بيوصل للفاتورة نفسها، من أولها لآخرها
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٥) إدراج فاتورة في شركة بلا مخزن افتراضي ⇒ INV_WH_UNRESOLVED ==="
OUT=$($PSQL_BASE 2>&1 <<'SQL'
begin;
do $$
declare t uuid := gen_random_uuid(); c uuid := gen_random_uuid(); msg text;
begin
  insert into public.tenants (id,name,slug) values (t,'حواف ٥','e5-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values
    (gen_random_uuid(),t,'مخزن ١',true), (gen_random_uuid(),t,'مخزن ٢',true);
  insert into public.customers (id,tenant_id,name) values (c,t,'عميل');
  begin
    insert into public.invoices (tenant_id,invoice_number,customer_id,invoice_date,status,approval_status,subtotal,tax_amount,discount_amount,total_amount)
      values (t,'E5-1',c,current_date,'pending','pending',100,0,0,100);
    raise exception 'الفاتورة اتقبلت من غير مخزن';
  exception when sqlstate '23514' then
    get stacked diagnostics msg = message_text;
    if msg not like 'INV_WH_UNRESOLVED%' then raise; end if;
    raise notice 'E5_OK %', msg;
  end;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q E5_OK && ok "الفاتورة اترفضت: $(echo "$OUT" | grep E5_OK | sed 's/.*E5_OK //' | cut -c1-110)" || { bad "فشل ٥"; echo "$OUT" | head -6; }

# ─────────────────────────────────────────────────────────────
# ٦) كسر التعادل — معاملات منفصلة، وبترتيب إدخال معكوس
#    كل نداء في اتصال مستقل (مش نفس المعاملة)، والترتيب بيتعكس بين الشركتين
#    عشان يبان إن النتيجة مش بتعتمد على ترتيب الإدخال.
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٦) كسر التعادل — قاعدة مؤقتة، معاملات منفصلة، ترتيب معكوس ==="
# **قاعدة مؤقتة، مش نفس القاعدة.** السيناريو ده لازم يلتزم عشان النداءات تبقى في
# معاملات منفصلة، وصفوف المستأجرين **مش قابلة للتنضيف** بعد الالتزام:
# activity_logs عليه حارس append-only بيرفض DELETE، والمفتاح الأجنبي بيمنع حذف
# المستأجر. فبدل تنضيف «بيحاول»، بنشغّل السيناريو في قاعدة بتتحذف كلها.
TIE_DB="${DB}_tie_$$"
TB="psql -h ${PGHOST:-/tmp} -p ${PGPORT:-5434} -U ${PGUSER:-postgres} -d $TIE_DB -X -q -tA -v ON_ERROR_STOP=0"
if ! createdb -h "${PGHOST:-/tmp}" -p "${PGPORT:-5434}" -U "${PGUSER:-postgres}" -T "$DB" "$TIE_DB" 2>/dev/null; then
  bad "فشل ٦: ماقدرتش أعمل القاعدة المؤقتة $TIE_DB"
else
  $TB >/dev/null 2>&1 <<'SQL'
create table _tie(tenant uuid, lo uuid, hi uuid);
do $$
declare t uuid := gen_random_uuid(); w1 uuid := gen_random_uuid(); w2 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid();
begin
  insert into public.tenants (id,name,slug) values (t,'تعادل أ','tie-a-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w1,t,'أ',true),(w2,t,'ب',true);
  insert into public.products (id,tenant_id,name,sku) values
    (p1,t,'ص١','TIE-A1-'||left(t::text,6)),(p2,t,'ص٢','TIE-A2-'||left(t::text,6)),(p3,t,'ص٣','TIE-A3-'||left(t::text,6));
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values
    (t,p1,w1,10), (t,p2,w2,4), (t,p3,w2,6);
  insert into public.stock_movements (tenant_id,product_id,to_warehouse_id,movement_type,quantity,reference_type)
    values (t,p1,w1,'in',10,'test_seed'), (t,p2,w2,'in',4,'test_seed'), (t,p3,w2,'in',6,'test_seed');
  insert into _tie values (t, least(w1,w2), greatest(w1,w2));
end $$;
SQL
  T=$($TB -c "select tenant from _tie"); LO=$($TB -c "select lo from _tie")
  R1=$($TB -c "select public.nz_default_warehouse('$T')")
  R2=$($TB -c "select public.nz_default_warehouse('$T')")
  R3=$($TB -c "select public.nz_default_warehouse('$T')")
  if [ -n "$LO" ] && [ "$R1" = "$LO" ] && [ "$R2" = "$LO" ] && [ "$R3" = "$LO" ]; then
    ok "٣ معاملات منفصلة (٣ اتصالات) رجّعوا الأدنى id ($LO) — مش نداء واحد مكرر"
  else
    bad "فشل ٦: المتوقع $LO والمرجّع '$R1' / '$R2' / '$R3'"
  fi
  # الترتيب المعكوس
  $TB >/dev/null 2>&1 <<'SQL2'
do $$
declare t uuid := gen_random_uuid(); w1 uuid := gen_random_uuid(); w2 uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid();
begin
  insert into public.tenants (id,name,slug) values (t,'تعادل ب','tie-b-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w2,t,'ب',true),(w1,t,'أ',true);
  insert into public.products (id,tenant_id,name,sku) values
    (p3,t,'ص٣','TIE-B3-'||left(t::text,6)),(p2,t,'ص٢','TIE-B2-'||left(t::text,6)),(p1,t,'ص١','TIE-B1-'||left(t::text,6));
  insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values
    (t,p3,w2,6), (t,p2,w2,4), (t,p1,w1,10);
  insert into public.stock_movements (tenant_id,product_id,to_warehouse_id,movement_type,quantity,reference_type)
    values (t,p3,w2,'in',6,'test_seed'), (t,p2,w2,'in',4,'test_seed'), (t,p1,w1,'in',10,'test_seed');
  insert into _tie values (t, least(w1,w2), greatest(w1,w2));
end $$;
SQL2
  T2=$($TB -c "select tenant from _tie offset 1"); LO2=$($TB -c "select lo from _tie offset 1")
  RX=$($TB -c "select public.nz_default_warehouse('$T2')")
  if [ -n "$LO2" ] && [ "$RX" = "$LO2" ]; then
    ok "بترتيب إدخال معكوس برضه اختار الأدنى id — النتيجة مش بتعتمد على ترتيب الإدخال"
  else
    bad "فشل ٦ب: المتوقع $LO2 والمرجّع '$RX'"
  fi
  # الحذف **متحقَّق منه**: لو القاعدة فضلت، الاختبار بيفشل
  dropdb -h "${PGHOST:-/tmp}" -p "${PGPORT:-5434}" -U "${PGUSER:-postgres}" --if-exists "$TIE_DB" 2>/dev/null
  LEFT_DB=$($PSQL_BASE -c "select count(*) from pg_database where datname='$TIE_DB'")
  if [ "$LEFT_DB" = "0" ]; then
    ok "القاعدة المؤقتة $TIE_DB اتحذفت — صفر صفوف باقية في قاعدة القياس"
  else
    bad "القاعدة المؤقتة $TIE_DB لسه موجودة — الاختبار بيلتزم بيانات ولازم يتوقف"
  fi
fi

# ─────────────────────────────────────────────────────────────
# ٧) السالب/الكسر/NULL — مستحيلة على السكيما، والقيد هو الدليل
#    quantity integer NOT NULL ⇒ الكسر مستحيل بالنوع وNULL بالـNOT NULL.
#    nz_stock_guard بيرفض أي quantity < 0 بـSTOCK_NEGATIVE / NZ003.
#    **ده بيثبت رفض السالب الجديد — مش استبعاد لوجود رصيد سالب قديم في البيانات.**
# ─────────────────────────────────────────────────────────────
echo; echo "=== ٧) السالب/الكسر/NULL — مستحيلة بالقيد ==="
OUT=$($PSQL_BASE 2>&1 <<'SQL'
begin;
do $$
declare t uuid := gen_random_uuid(); w uuid := gen_random_uuid(); p uuid := gen_random_uuid();
  typ text; nul text;
begin
  insert into public.tenants (id,name,slug) values (t,'حواف ٧','e7-'||left(t::text,8));
  insert into public.warehouses (id,tenant_id,name,is_active) values (w,t,'مخزن',true);
  insert into public.products (id,tenant_id,name,sku) values (p,t,'صنف','E7-1');
  select data_type, is_nullable into typ, nul from information_schema.columns
   where table_schema='public' and table_name='product_stock' and column_name='quantity';
  raise notice 'E7_TYPE % %', typ, nul;
  begin
    insert into public.product_stock (tenant_id,product_id,warehouse_id,quantity) values (t,p,w,-1);
    raise exception 'الصف السالب اتقبل';
  exception when sqlstate 'NZ003' then raise notice 'E7_NEG';
  end;
end $$;
rollback;
SQL
)
echo "$OUT" | grep -q "E7_TYPE integer NO" && ok "quantity = integer NOT NULL ⇒ الكسر وNULL مستحيلان بالنوع" || { bad "نوع العمود مختلف"; echo "$OUT" | head -4; }
echo "$OUT" | grep -q "E7_NEG" && ok "السالب الجديد مرفوض بـNZ003 (مقاس). ده مش دليل على عدم وجود رصيد سالب قديم" || { bad "الصف السالب اتقبل"; echo "$OUT" | head -4; }

echo
[ "$FAIL" -eq 0 ] && echo "النتيجة: ✔" || echo "النتيجة: ✘"
exit "$FAIL"
