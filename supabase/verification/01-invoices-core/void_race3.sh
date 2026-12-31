#!/usr/bin/env bash
# H08b — void_invoice: إعادة القراءة بعد انتظار القفل، والقرار الحتمي للإعادة.
#
# السؤال اللي بيجاوب عليه: لما جلستين يطلبوا إلغاء نفس الفاتورة في نفس اللحظة،
# هل التانية **بتستنى** القفل وبعدها **تقرا الحالة الملتزمة** وتاخد قرارها —
# ولا بتفشل بسرعة، ولا بتعدّي وتعمل عكس تاني؟
#
# الحكم على **أثر**، مش على عتبة زمنية: الوقت اللي بتستناه ب بيتغيّر مع الجهاز،
# فمش شرط للنجاح. اللي شرط:
#   ١. اتشاف لـب قفل **غير ممنوح** على invoices وهي شغالة  (⇒ استنّت فعلًا)
#   ٢. ب رجّعت reason_code = ALREADY_VOIDED
#   ٣. reversing_journal_id اللي رجّعته ب = القيد الملتزم الوحيد في القاعدة
#      (⇒ قرارها جاء بعد التزام أ، وقرأت أثره)
#   ٤. قيد invoice_void واحد بس، وسطور العكس = سطور القيد الأصلي
#   ٥. إعادة تتابعية بترجّع نفس الأثر ونفس المعرّف، والقيود فضلت ١
#
# البصمات اللي القياس عليها:
#   20261228203000_h08b_void_invoice_lock.sql        fa4137e28a51587c…
#   20261228203001_h08b_void_invoice_idempotent.sql  037429ac79e0ef93…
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
for m in 20261228203000_h08b_void_invoice_lock.sql 20261228203001_h08b_void_invoice_idempotent.sql; do
  $P -f "supabase/migrations/$m" >/dev/null 2>&1 || { echo "تعذّر تطبيق $m"; exit 1; }
done
echo "الفهرس الفريد: $($P -c "select count(*) from pg_indexes where indexname='uq_journals_invoice_void_once'")"

INV=$($P -c "select i.id from invoices i
             where i.status='approved'
               and exists (select 1 from journals j where j.source_type='invoice' and j.source_id=i.id)
               and not exists (select 1 from payments p where p.invoice_id=i.id)
               and not exists (select 1 from journals j2 where j2.source_type='invoice_void' and j2.source_id=i.id)
             limit 1")
[ -z "$INV" ] && { echo "مفيش فاتورة صالحة في $DB"; exit 1; }
echo "الفاتورة: $INV"
echo "(كل تشغيل بيستهلك فاتورة معتمدة واحدة — الإلغاء مش بيترجع)"

# أ: بتقفل الصف وتنام ٣ ثواني جوه المعاملة
$P -c "begin; select void_invoice('$INV','A') as a; select pg_sleep(3); commit;" > "$TMP/a.log" 2>&1 &
APID=$!

# استنى لحد ما أ تمسك القفل فعلًا
for _ in $(seq 1 60); do
  [ "$($P -c "select count(*) from pg_locks l join pg_class c on c.oid=l.relation
              where c.relname='invoices' and l.granted")" -gt 0 ] && break
  sleep 0.1
done

# ب: بتنادي وهي عارفة إن القفل ماسك
$P -c "select void_invoice('$INV','B') as b;" > "$TMP/b.log" 2>&1 &
BPID=$!

# الأثر: ب واقفة مستنية قفل غير ممنوح على invoices
WAITED=0
for _ in $(seq 1 100); do
  # القفل المنتظر مش بالضرورة على الصف: قفل الصف بيتحوّل لانتظار على
  # transactionid (relation = NULL). فالمقياس على الجلسة اللي بتشغّل void_invoice.
  n=$($P -c "select count(*) from pg_locks l join pg_stat_activity a on a.pid=l.pid
             where not l.granted and a.query like '%void_invoice%'")
  if [ "${n:-0}" -gt 0 ]; then WAITED=1; break; fi
  kill -0 $BPID 2>/dev/null || break
  sleep 0.05
done
wait $APID $BPID 2>/dev/null

BJSON=$(cat "$TMP/b.log")
# المعرّف من القاعدة مش من مخرجات أ: القيد الملتزم هو الحقيقة.
AID=$($P -c "select id from journals where source_type='invoice_void' and source_id='$INV'")
BID=$(echo "$BJSON" | grep -o '"reversing_journal_id": "[^"]*"' | head -1 | sed 's/.*: "//; s/"$//')
BCODE=$(echo "$BJSON" | grep -o '"reason_code": "[^"]*"' | head -1 | sed 's/.*: "//; s/"$//')
ORIGLINES=$($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id
                   where j.source_type='invoice' and j.source_id='$INV'")

echo
echo "— ١) جلستان متزامنتان —"
echo "  أ: ${AID:-<لا شيء>}"
echo "  ب: ${BCODE:-<لا شيء>} · ${BID:-<لا شيء>}"
chk "ب اتشافت مستنية قفل غير ممنوح" "$WAITED" "1"
chk "ب رجّعت ALREADY_VOIDED" "$BCODE" "ALREADY_VOIDED"
chk "معرّف قيد العكس عند ب = عند أ" "$BID" "$AID"
chk "قيود invoice_void" "$($P -c "select count(*) from journals where source_type='invoice_void' and source_id='$INV'")" "1"
chk "سطور العكس = سطور القيد الأصلي ($ORIGLINES)" "$($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id
                          where j.source_type='invoice_void' and j.source_id='$INV'")" "$ORIGLINES"

# ٦) المتنافس الخاسر بلا أثر: مفيش صف قيد ولا سطر عكس زيادة
chk "عدد قيود الفاتورة (أصلي + عكس) = ٢" \
    "$($P -c "select count(*) from journals where source_id='$INV' and source_type in ('invoice','invoice_void')")" "2"
chk "سطور القيود = ضعف الأصل ($((ORIGLINES*2)))" \
    "$($P -c "select count(*) from journal_entries je join journals j on j.id=je.journal_id
              where j.source_id='$INV' and j.source_type in ('invoice','invoice_void')")" "$((ORIGLINES*2))"
chk "مفيش قيد عكس تاني بأي مصدر" \
    "$($P -c "select count(*) from journals where source_id='$INV' and source_type<>'invoice' and source_type<>'invoice_void'")" "0"

echo
echo "— ٢) إعادة تتابعية بعد النجاح —"
CJSON=$($P -c "select void_invoice('$INV','C') as c;" 2>&1)
CID=$(echo "$CJSON" | grep -o '"reversing_journal_id": "[^"]*"' | head -1 | sed 's/.*: "//; s/"$//')
CCODE=$(echo "$CJSON" | grep -o '"reason_code": "[^"]*"' | head -1 | sed 's/.*: "//; s/"$//')
chk "إعادة تتابعية: نفس الكود" "$CCODE" "ALREADY_VOIDED"
chk "إعادة تتابعية: نفس المعرّف" "$CID" "$AID"
chk "القيود فضلت" "$($P -c "select count(*) from journals where source_type='invoice_void' and source_id='$INV'")" "1"

echo
if [ "$bad" -eq 0 ]; then echo "النتيجة: ✔ — $ok فحص"; else echo "النتيجة: ✘ — $bad إخفاق من $((ok+bad))"; fi
exit $([ "$bad" -eq 0 ] && echo 0 || echo 1)
