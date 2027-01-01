#!/usr/bin/env bash
# اختبار الأرضية: أداة توليد ترحيل التجديد بترفض أي رقم أقل من الأرضية، ومابتكتبش حاجة.
#
# الأرضية موجودة لأن شجرة الفرع مافيهاش الفروع التانية: «أعلى رقم عندي» مش دليل تفرّد.
# الأرقام المحجوزة خارج شجرتي: #91 (060000–060400) · #96 (016000) · wave3 (من 120000).
#
# التشغيل: bash scripts/parity/tests/version_floor.sh <dsn-فيه-حزم-المصالحة> <dsn-بلا-حزم>
set -uo pipefail
CUR=${1:?لازم dsn بناء فيه حزم المصالحة}
SRC=${2:?لازم dsn بناء بلا حزم المصالحة}
GEN=scripts/parity/build_money_impl_from_latest.py
FLOOR=20261231130000
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/migrations" "$TMP/rollbacks"
rc=0

# ١) auto بيحترم الأرضية
# الأداة بتطلب --after-dsn إجباريًا (بصمات الحراسة). الاختبار بيدّيها البناء اللي
# فيه حزم المصالحة مطبَّقة، وده اللي فيها الأجسام اللي بتتاخد منها البصمة.
got=$(python3 "$GEN" --source-dsn "$SRC" --current-dsn "$CUR" --after-dsn "$CUR" --version auto \
        --outdir "$TMP/migrations" --name floor_probe >"$TMP/auto.out" 2>&1 && \
      ls "$TMP/migrations" | sed 's/_.*//' | head -1)
if [ "$got" -ge "$FLOOR" ] 2>/dev/null; then
  echo "OK: auto ولّد على $got (>= $FLOOR)"
else
  echo "FAIL: auto طلع '$got' — أقل من الأرضية أو مفيش ملف"; cat "$TMP/auto.out"; rc=1
fi
rm -f "$TMP/migrations"/* "$TMP/rollbacks"/*

# ٢) رقم أقل من الأرضية: مرفوض ومفيش ملف
python3 "$GEN" --source-dsn "$SRC" --current-dsn "$CUR" --after-dsn "$CUR" --version 20261231060000 \
  --outdir "$TMP/migrations" --name floor_probe >"$TMP/low.out" 2>&1
low=$?
m=$(ls "$TMP/migrations" | wc -l); r=$(ls "$TMP/rollbacks" | wc -l)
if [ "$low" -eq 1 ] && [ "$m" -eq 0 ] && [ "$r" -eq 0 ]; then
  echo "OK: رقم أقل من الأرضية → exit=1 · migrations=0 · rollbacks=0"
else
  echo "FAIL: رقم أقل من الأرضية → exit=$low · migrations=$m · rollbacks=$r"; rc=1
fi

# ٣) أرضية أعلى بتغلب
# (مراجعة #100، البند ٢) الأرضية العالية كانت رقمًا ثابتًا (20261231140000)؛ أول ما
# الشجرة عدّت الرقم ده بقى الاختبار بيفشل لأن أعلى رقم في الشجرة بيغلب الأرضية —
# وده سلوك صح، والثابت هو الغلط. بقت بتتحسب من أعلى رقم في الشجرة + ساعة.
top=$(ls supabase/migrations/*.sql | xargs -n1 basename | sed 's/_.*//' | sort | tail -1)
hi=$(python3 - "$top" <<'PYEOF'
import sys, datetime
v = sys.argv[1]
dt = datetime.datetime.strptime(v, "%Y%m%d%H%M%S") + datetime.timedelta(hours=1)
print(dt.strftime("%Y%m%d%H%M%S"))
PYEOF
)
python3 "$GEN" --source-dsn "$SRC" --current-dsn "$CUR" --after-dsn "$CUR" --version auto --min-version "$hi" \
  --outdir "$TMP/migrations" --name floor_probe >"$TMP/hi.out" 2>&1
got2=$(ls "$TMP/migrations" | sed 's/_.*//' | head -1)
if [ "$got2" = "$hi" ]; then
  echo "OK: أرضية أعلى ($hi) بتغلب أعلى رقم في الشجرة"
else
  echo "FAIL: أرضية أعلى — طلع '$got2' بدل $hi"; cat "$TMP/hi.out"; rc=1
fi
exit $rc
