#!/usr/bin/env bash
# H08c — الجمود على مسار مجموع الإشعار الدائن.
#
# **الأرقام اللي في writers.md (٠ ← ٣١ ← ٠ جمود) اتولدت من السكربت ده
#   على القاعدة النضيفة (استرجاع ٢٨ ديسمبر + الحزمة).**
#
# بيقيس حاجتين:
#   الجزء ١ — حمل حقيقي: ٨ جلسات × ٤ إدخالات على نفس الإشعار، متزامنة.
#             المتوقع صفر جمود. ولو حصل جمود، الاختبار بيفشل وبيسّم الجلسة
#             اللي اتقتلت.
#   الجزء ٢ — جمود مفتعل: جلستين بيقفلوا نفس الصفين بترتيب معاكس. لازم واحدة
#             بس تفشل، وأثرها يرجع **بالكامل** — مفيش صف سايب نص شغل.
#
# البصمة: 20261228220001_h08c_amount_locks_nokey.sql  0db84cd380d72499…
set -uo pipefail
cd "$(dirname "$0")/../../.." || exit 1

DB=${1:-${DB:-t_h08b}}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"; PH=$PGHOST; PP=$PGPORT; PU=$PGUSER
P="psql -h $PH -p $PP -U $PU -d $DB -X -tA -q"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

ok=0; bad=0
chk(){ if [ "$2" = "$3" ]; then echo "  ✔ $1"; ok=$((ok+1));
       else echo "  ✘ $1"; echo "     متوقع: $3"; echo "     طلع  : $2"; bad=$((bad+1)); fi; }

echo "قاعدة: $DB"
$P -f supabase/migrations/20261228220001_h08c_amount_locks_nokey.sql >/dev/null 2>&1 \
  || { echo "تعذّر تطبيق الترحيل"; exit 1; }

# فيكستشر مسودة جديدة كل تشغيل: المزامنة بتحصل على المسودة بس
# (sync_credit_note_amount بيرجع فورًا لو الحالة مش draft).
CN=$($P -c "insert into credit_notes (credit_note_number, invoice_id, customer_id, tenant_id, amount, reason, status)
            select 'T-H08C-'||to_char(clock_timestamp(),'HH24MISSMS'), i.id, i.customer_id, i.tenant_id, 0, 'h08c fixture', 'draft'
            from invoices i where i.customer_id is not null order by i.created_at desc limit 1
            returning id")
[ -z "$CN" ] && { echo "تعذّر إنشاء فيكستشر"; exit 1; }
TEN=$($P -c "select tenant_id from credit_notes where id='$CN'")
PROD=$($P -c "select id from products limit 1")
echo "الإشعار (مسودة): $CN"

# ── الجزء ١: ٨ جلسات × ٤ إدخالات ──────────────────────────────────────────
echo
echo "— ١) ٨ جلسات × ٤ إدخالات على نفس الإشعار —"
BEFORE=$($P -c "select count(*) from credit_note_items where credit_note_id='$CN'")
for s in $(seq 1 8); do
  (
    { echo "begin;"
      for i in 1 2 3 4; do
        echo "insert into credit_note_items (tenant_id,credit_note_id,product_id,quantity,unit_price,total_price)
              values ('$TEN','$CN','$PROD',1,1,1);"
      done
      echo "commit;"
    } | $P > "$TMP/s$s.log" 2>&1
  ) &
done
wait

DEAD=0
for s in $(seq 1 8); do
  if grep -qiE 'deadlock detected|40P01' "$TMP/s$s.log"; then
    DEAD=$((DEAD+1))
    echo "     جلسة $s اتقتلت بالجمود:"; sed -n '1,3p' "$TMP/s$s.log" | sed 's/^/       /'
  fi
done
AFTER=$($P -c "select count(*) from credit_note_items where credit_note_id='$CN'")
chk "جمود في الحمل" "$DEAD" "0"
chk "بنود اتضافت (٨×٤)" "$((AFTER-BEFORE))" "32"
chk "amount = مجموع البنود" \
    "$($P -c "select (cn.amount = (select coalesce(sum(total_price),0) from credit_note_items where credit_note_id=cn.id))::text from credit_notes cn where cn.id='$CN'")" "true"

# ── الجزء ٢: جمود مفتعل ومراجعة رجوع الأثر ────────────────────────────────
echo
echo "— ٢) جمود مفتعل: صفين بترتيب معاكس —"
mapfile -t CNS < <($P -c "select id from credit_notes order by created_at desc limit 2")
C1=${CNS[0]}; C2=${CNS[1]}
$P -c "update credit_notes set reason=null where id in ('$C1','$C2')" >/dev/null 2>&1

$P -c "begin; select 1 from credit_notes where id='$C1' for update; select pg_sleep(1);
       select 1 from credit_notes where id='$C2' for update;
       update credit_notes set reason='DL-A' where id='$C1'; commit;" > "$TMP/dA.log" 2>&1 &
$P -c "begin; select 1 from credit_notes where id='$C2' for update; select pg_sleep(1);
       select 1 from credit_notes where id='$C1' for update;
       update credit_notes set reason='DL-B' where id='$C2'; commit;" > "$TMP/dB.log" 2>&1 &
wait

NDEAD=$(grep -ciE 'deadlock detected|40P01' "$TMP/dA.log" "$TMP/dB.log" 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')
echo "  جمود مفتعل: $NDEAD"
chk "جمود واحد بالظبط" "$NDEAD" "1"
A_MARK=$($P -c "select count(*) from credit_notes where id='$C1' and reason='DL-A'")
B_MARK=$($P -c "select count(*) from credit_notes where id='$C2' and reason='DL-B'")
chk "علامة الجلسة الناجية موجودة" "$((A_MARK+B_MARK))" "1"
chk "علامة الجلسة اللي اتقتلت مرجوعة" "$((A_MARK*B_MARK))" "0"
# الفيكستشر بس: إشعارات قديمة مؤكدة ممكن يكون amount بتاعها مش متزامن أصلًا
# (المزامنة على المسودة بس) — فمش مقياس على الجمود.
chk "مفيش صف نص شغل: amount = مجموع البنود للفيكستشر" \
    "$($P -c "select (cn.amount = (select coalesce(sum(total_price),0) from credit_note_items where credit_note_id=cn.id))::text from credit_notes cn where cn.id='$C1'")" "true"
chk "بنود الفيكستشر ما اتغيّرتش في جزء الجمود" \
    "$($P -c "select count(*) from credit_note_items where credit_note_id='$C1'")" "$AFTER"
chk "مفيش جلسة سايبة" \
    "$($P -c "select count(*) from pg_stat_activity where datname='$DB' and state='idle in transaction'")" "0"

echo
if [ "$bad" -eq 0 ]; then echo "النتيجة: ✔ — $ok فحص"; else echo "النتيجة: ✘ — $bad إخفاق من $((ok+bad))"; fi
exit $([ "$bad" -eq 0 ] && echo 0 || echo 1)
