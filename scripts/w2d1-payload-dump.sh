#!/usr/bin/env bash
# ============================================================================
# W2-D1 · تفريغ **رد الخادم الفعلي** لحمولات الواجهة (مراجعة الشريك على #101، البند ٣)
# ----------------------------------------------------------------------------
# المشكلة: اختبارات الخادم كانت بتقيس شكل الرد، واختبارات الكارت كانت بتقيس الكارت
# على حمولة مكتوبة بالإيد — والوصلة بينهم ما كانتش مقاسة. السكربت ده بياخد الرد
# الحقيقي من `public.get_dashboard_overview()` لكل حالة، ويكتبه ملفات JSON في
# `src/components/dashboard/__tests__/__server-payloads__/`، واختبار الواجهة بيقرا
# **نفس الملفات** ويمشي منها للنص المعروض.
#
# البوابة بتعيد التفريغ في كل تشغيل وبتقارنه بالملفات المثبتة (`diff`)، فأي فرق بين
# رد الخادم والحمولة اللي الاختبار شغّال عليها = فشل صريح. يعني الملفات دي مش
# «عيّنة مكتوبة بالإيد»، هي مخرجات الخادم من نفس الشجرة.
#
# الاستخدام: DB="postgres://..." bash scripts/w2d1-payload-dump.sh [OUTDIR]
# شرط: `scripts/w2d1-fixture.sql` اشتغل على نفس القاعدة، والحزمة مطبَّقة.
# ============================================================================
set -uo pipefail
DB="${DB:?لازم DB}"
OUT="${1:-src/components/dashboard/__tests__/__server-payloads__}"
PSQL=(psql "$DB" -X -q -tA -v ON_ERROR_STOP=1)
TA=11111111-1111-1111-1111-111111111111
TB=22222222-2222-2222-2222-222222222222
U_ADMIN=aaaaaaaa-0000-0000-0000-000000000001
mkdir -p "$OUT" || exit 2

# الرد كما بيرجع للمستخدم (authenticated + claim)، والحمولة بتتطبَّع في معاملة بترجع:
# كل حالة بتبدأ من نفس بيانات التجهيز، فالأرقام قابلة للتكرار.
payload() { # setup_sql
  printf "begin;\nselect set_config('request.jwt.claim.sub','%s',true);\n%s\nset local role authenticated;\nselect public.get_dashboard_overview()::text; rollback;" "$U_ADMIN" "$1" \
    | "${PSQL[@]}" -f - 2>&1 | tail -1
}

# التطبيع (معلن في الوثيقة، ومفيش تطبيع لغيره):
#   ١) مفتاح الشهر → `YYYY-MM`: الحقل الوحيد اللي بيتغيّر مع الوقت، والملف المثبت لازم
#      يفضل صالح في أي شهر.
#   ٢) الأرقام → قيمة عددية واحدة لأقرب منزلتين: نفس الرقم ممكن يطلع `6.00` أو `6`
#      حسب نسخة `jq`/`numeric` في البيئة، والفرق في **شكل** الرقم مش في قيمته. التطبيع
#      بيرجّع القيمة الرقمية نفسها، فالمقارنة بتبقى على القيمة.
normalize() {
  jq -S '(.monthly_sales[]?.month) |= "YYYY-MM"
         | walk(if type == "number" then ((. * 100 | round) / 100) else . end)'
}

emit() { # name setup_sql
  local name="$1" out
  out=$(payload "$2")
  if ! printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    echo "::error::W2-D1 payload: الحالة $name ما رجّعتش JSON صالح: $(printf '%s' "$out" | head -c 300)"
    exit 1
  fi
  if printf '%s' "$out" | jq -e 'has("error")' >/dev/null 2>&1; then
    echo "::error::W2-D1 payload: الحالة $name رجّعت خطأ: $(printf '%s' "$out" | head -c 200)"
    exit 1
  fi
  printf '%s' "$out" | normalize > "$OUT/$name.json"
  # (مراجعة الشريك، البند ٤) السجل بيفرّق بين الاتنين: الخام اللي رجع من الخادم،
  # والمطبَّع اللي الملف المثبت متقارن بيه. بصمة الخام بتتغيّر مع الشهر (مفتاح
  # الشهر جوه الرد)، وبصمة المطبَّع هي اللي مستقرة ومربوطة بالملف.
  local raw_b norm_b
  raw_b=$(printf '%s' "$out" | wc -c)
  norm_b=$(wc -c < "$OUT/$name.json")
  echo "PAYLOAD $name · خام $raw_b بايت sha256=$(printf '%s' "$out" | sha256sum | cut -c1-16) · مطبَّع $norm_b بايت sha256=$(sha256sum < "$OUT/$name.json" | cut -c1-16) → $OUT/$name.json"
}

# إدخال فاتورة زي التطبيق: pending ← البنود ← الاعتماد.
mk_invoice() { # id number product price [approve]
  printf "insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('%s','%s','pending','pending','%s',%s,%s,'88888888-0000-0000-0000-000000000001',now());\n" "$1" "$2" "$TA" "$4" "$4"
  printf "insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'%s','%s',1,%s,%s,'%s');\n" "$1" "$3" "$4" "$4" "$TA"
  if [ "${5:-1}" = "1" ]; then
    printf "update public.invoices set approval_status='approved', status='approved' where id='%s';\n" "$1"
  fi
}

CLEAN=$(mk_invoice '33333333-0000-0000-0000-0000000000f1' 'W2-D1-P-C' '99999999-0000-0000-0000-000000000003' 10)
UNKNOWN=$(mk_invoice '33333333-0000-0000-0000-0000000000f2' 'W2-D1-P-U' '99999999-0000-0000-0000-000000000001' 10)
SUSPECT=$(mk_invoice '33333333-0000-0000-0000-0000000000f3' 'W2-D1-P-S' '99999999-0000-0000-0000-000000000002' 10)
ZERO=$(mk_invoice '33333333-0000-0000-0000-0000000000f4' 'W2-D1-P-Z' '99999999-0000-0000-0000-000000000001' 0)

# (مراجعة الشريك، البند ٣) «سليم» لازم يكون **سليم فعلًا**: فاتورة التجهيز المعلقة
# بتتشال، وإلا الشهر فيه بند غير معتمد وحالته لازم تبقى `partial_approval` مش `complete`.
CLEAN_MONTH="delete from public.invoice_items where tenant_id = '$TA';
delete from public.invoices where tenant_id = '$TA';"

# ١) شهر سليم: بنود معتمدة بس وتكلفتها معروفة ⇒ الهامش رقم كامل، ومفيش علامة ولا سبب.
emit healthy "$CLEAN_MONTH
$CLEAN"
# ٢) تكلفة غير معروفة ⇒ الهامش تقديري (علامة، مش صفر).
emit estimated_unknown_cost "$CLEAN_MONTH
$UNKNOWN"
# ٢ب) شهر مختلط: بند معتمد + فاتورة التجهيز المعلقة ⇒ `partial_approval`، والرقم
# بيتحسب من المعتمد بس ومابيتشالش بصمت.
emit partial_approval "$CLEAN"
# ٣) بند منتجه من شركة تانية ⇒ حجب كامل مع سبب.
emit suspect_blocked "$CLEAN
$SUSPECT"
# ٤) بنود الشهر فواتيرها لسه مش معتمدة (فاتورة التجهيز المعلقة) ⇒ مش «مفيش بنود».
emit pending_approval ""
# ٥) شهر فاضي فعلًا: مفيش بنود ولا فواتير ⇒ «مفيش بنود».
emit no_rows "delete from public.invoice_items where tenant_id = '$TA';
delete from public.invoices where tenant_id = '$TA';"
# ٦) بنود موجودة وإيرادها صفر ⇒ النسبة مش محسوبة (مش ٠٪).
emit zero_revenue "$CLEAN_MONTH
$ZERO"
# ٧) شهر كل بنوده على فواتير ملغية: فيه بنود، بس مفيش بنود سارية — مش «مفيش بنود».
emit cancelled_only "$CLEAN_MONTH
$(mk_invoice '33333333-0000-0000-0000-0000000000c1' 'W2-D1-P-CAN' '99999999-0000-0000-0000-000000000003' 10 'now()' 0)
update public.invoices set status='cancelled', approval_status='cancelled' where id='33333333-0000-0000-0000-0000000000c1';"
# ٨) مختلط: معتمد + ملغي ⇒ الرقم بيتحسب من المعتمد، والملغي معلن على محوره.
emit cancelled_mixed "$CLEAN_MONTH
$CLEAN
$(mk_invoice '33333333-0000-0000-0000-0000000000c2' 'W2-D1-P-CMX' '99999999-0000-0000-0000-000000000003' 10 'now()' 0)
update public.invoices set status='cancelled', approval_status='cancelled' where id='33333333-0000-0000-0000-0000000000c2';"
# ٩) بند على شركة تانية على فاتورة شركة الشركة: مستبعد، والاستبعاد معلن.
# البند بيتكتب من الأول بشركة تانية (التعديل على tenant_id ممنوع بحارس الكتابة).
emit cross_tenant_excluded "$CLEAN_MONTH
$CLEAN
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id,created_at) values ('33333333-0000-0000-0000-0000000000c3','W2-D1-P-XT','approved','approved','$TA',10,10,'88888888-0000-0000-0000-000000000001',now());
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values (gen_random_uuid(),'33333333-0000-0000-0000-0000000000c3','99999999-0000-0000-0000-000000000003',1,10,10,'$TB');
-- إضافة بند بترجّع الاعتماد (`trg_reset_approval_on_edit`)، فبنعتمد تاني عشان الفاتورة
-- تفضل داخل أساس الهامش — وإلا البند بيتستبعد بسبب الاعتماد مش بسبب فلتر الشركة.
update public.invoices set approval_status='approved', status='approved' where id='33333333-0000-0000-0000-0000000000c3';"
echo "::notice::W2-D1 payload: ١٠ حالات اتفَرّغت من رد الخادم نفسه"
