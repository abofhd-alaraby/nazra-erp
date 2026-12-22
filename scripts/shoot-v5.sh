#!/bin/bash
# Render the v5 invoice screen from fixtures and take the review screenshots.
#   ./scripts/shoot-v5.sh            fixtures, current DB (new columns missing)
#   ./scripts/shoot-v5.sh ready      fixtures, DB after migration v6 (columns present)
set -u
cd /downloads/nazra-erp
SUFFIX="${1:-}"
DBPARAM=""
OUT=""
if [ "$SUFFIX" = "ready" ]; then DBPARAM="&db=ready"; OUT="-ready"; fi
export VITE_SUPABASE_URL=http://127.0.0.1:54321
export VITE_SUPABASE_PUBLISHABLE_KEY=dummy-anon-key
npx vite dev --port 5199 --host 127.0.0.1 > /tmp/vite.log 2>&1 &
SERVER=$!
for i in $(seq 1 30); do
  sleep 2
  if grep -q "ready in" /tmp/vite.log; then break; fi
done
sleep 4
echo "http: $(curl -s -o /tmp/page.html -w '%{http_code}' "http://127.0.0.1:5199/__dev__/invoice-v5?x=1${DBPARAM}")"
echo "nzv5 markers: $(grep -o 'nzv5' /tmp/page.html | wc -l)"
shot () { # $1 width, $2 height, $3 query, $4 output
  google-chrome --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
    --window-size=$1,$2 --virtual-time-budget=9000 \
    --screenshot="$4" "http://127.0.0.1:5199/__dev__/invoice-v5?$3" 2>&1 | tail -1
}
shot 1280 900 "x=1${DBPARAM}" "/downloads/ref/v5-1280${OUT}.png"
shot 390 844 "x=1${DBPARAM}" "/downloads/ref/v5-390${OUT}.png"
shot 1280 900 "state=block${DBPARAM}" "/downloads/ref/v5-1280-block${OUT}.png"
shot 390 844 "state=block${DBPARAM}" "/downloads/ref/v5-390-block${OUT}.png"
shot 1280 900 "state=manual${DBPARAM}" "/downloads/ref/v5-1280-manual${OUT}.png"
shot 1280 900 "state=manual&notes=empty${DBPARAM}" "/downloads/ref/v5-1280-notes${OUT}.png"
kill $SERVER 2>/dev/null
pkill -f "vite dev" 2>/dev/null
ls -la /downloads/ref/v5-*.png
grep -i "error" /tmp/vite.log | head -5
