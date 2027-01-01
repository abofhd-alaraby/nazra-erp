#!/usr/bin/env bash
# ============================================================================
# W2-D1 · أمر واحد: Postgres محمول + بوابة الحزمة كاملة
# ----------------------------------------------------------------------------
# (مراجعة 101، البند ١٠) القياس المحلي كان محتاج خطوات يدوية: تنزيل Postgres،
# واستخراج جسم الدالة بالإيد، وتشغيل الشيمة والبيانات كل واحدة لوحدها. الأمر ده
# بيعمل كل حاجة من الشجرة: بينزّل Postgres محمول (لو مش موجود)، بيشغّله، وبيشغّل
# scripts/w2d1-logic-harness/local-gate.sh (بناء الترحيلات → تجهيز → حزمة →
# التعريف النافذ → الاختبارات → تراجع → بصمة). مفيش استخراج يدوي: جسم الحزمة
# بيتقرا من ملف الترحيل نفسه.
#
# الاستخدام: bash scripts/w2d1-logic-harness/run.sh
# ============================================================================
set -uo pipefail
PGVER=${PGVER:-17.2.0}
PGDIR=${PGDIR:-/tmp/w2d1-pg}
PGDATA=${PGDATA:-/tmp/w2d1-pgdata}
PORT=${PORT:-55433}

if [ ! -x "$PGDIR/bin/initdb" ]; then
  echo "== تنزيل Postgres $PGVER المحمول"
  curl -sL -o /tmp/w2d1-pg.jar "https://repo1.maven.org/maven2/io/zonky/test/postgres/embedded-postgres-binaries-linux-amd64/${PGVER}/embedded-postgres-binaries-linux-amd64-${PGVER}.jar" || exit 1
  rm -rf /tmp/w2d1-pgjar && mkdir -p /tmp/w2d1-pgjar "$PGDIR"
  unzip -oq /tmp/w2d1-pg.jar postgres-linux-x86_64.txz -d /tmp/w2d1-pgjar || exit 1
  tar -xJf /tmp/w2d1-pgjar/postgres-linux-x86_64.txz -C "$PGDIR" || exit 1
fi
if [ ! -f "$PGDATA/PG_VERSION" ]; then
  echo "== تهيئة مجلد البيانات"
  "$PGDIR/bin/initdb" -D "$PGDATA" -U postgres --auth=trust >/tmp/w2d1-initdb.log 2>&1 || { tail -5 /tmp/w2d1-initdb.log; exit 1; }
fi
if ! "$PGDIR/bin/pg_isready" -h /tmp -p "$PORT" >/dev/null 2>&1; then
  echo "== تشغيل Postgres على المنفذ $PORT"
  "$PGDIR/bin/pg_ctl" -D "$PGDATA" -o "-p $PORT -k /tmp -c listen_addresses=" -l /tmp/w2d1-pg.log start >/dev/null 2>&1 || { tail -5 /tmp/w2d1-pg.log; exit 1; }
  sleep 2
fi

PGDIR="$PGDIR" PORT="$PORT" bash "$(dirname "$0")/local-gate.sh"
