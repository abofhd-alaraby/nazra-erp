#!/usr/bin/env bash
# استخدام: DB="postgres://..." scripts/w2-schema-fingerprint.sh out.txt
set -euo pipefail
DB="${DB:?set DB}"
out="${1:-/tmp/w2-fingerprint.txt}"
psql "$DB" -X -At -v ON_ERROR_STOP=1 -f "$(dirname "$0")/w2-schema-fingerprint.sql" > "$out"
echo "سطور البصمة: $(wc -l < "$out") → $out"
