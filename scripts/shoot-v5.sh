#!/bin/bash
# Render the v5 invoice screen from fixtures and take the two review screenshots.
set -u
cd /downloads/nazra-erp
export VITE_SUPABASE_URL=http://127.0.0.1:54321
export VITE_SUPABASE_PUBLISHABLE_KEY=dummy-anon-key
npx vite dev --port 5199 --host 127.0.0.1 > /tmp/vite.log 2>&1 &
SERVER=$!
for i in $(seq 1 30); do
  sleep 2
  if grep -q "ready in" /tmp/vite.log; then break; fi
done
sleep 4
echo "http: $(curl -s -o /tmp/page.html -w '%{http_code}' http://127.0.0.1:5199/__dev__/invoice-v5)"
echo "nzv5 markers: $(grep -o 'nzv5' /tmp/page.html | wc -l)"
google-chrome --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
  --window-size=1280,900 --virtual-time-budget=9000 \
  --screenshot=/downloads/ref/v5-1280.png "http://127.0.0.1:5199/__dev__/invoice-v5" 2>&1 | tail -1
google-chrome --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
  --window-size=390,844 --virtual-time-budget=9000 \
  --screenshot=/downloads/ref/v5-390.png "http://127.0.0.1:5199/__dev__/invoice-v5" 2>&1 | tail -1
google-chrome --headless=new --disable-gpu --no-sandbox --hide-scrollbars \
  --window-size=1280,900 --virtual-time-budget=9000 \
  --screenshot=/downloads/ref/v5-1280-block.png "http://127.0.0.1:5199/__dev__/invoice-v5?state=block" 2>&1 | tail -1
kill $SERVER 2>/dev/null
pkill -f "vite dev" 2>/dev/null
ls -la /downloads/ref/v5-*.png
grep -i "error" /tmp/vite.log | head -5
