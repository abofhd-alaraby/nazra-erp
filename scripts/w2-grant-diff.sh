#!/usr/bin/env bash
# W2-06 · فرق سطح المنح بين بيئتين (المنشورة ضد بناء من المستودع)
# الاستخدام: DB_A="postgres://..." DB_B="postgres://..." scripts/w2-grant-diff.sh
# بيطلع: دوال المستودع أوسع من الحيّة، والحيّة أوسع من المستودع، والدوال اللي في بيئة بس.
set -euo pipefail
[ -n "${DB_A:-}" ] && [ -n "${DB_B:-}" ] || { echo "usage: DB_A=url DB_B=url $0"; exit 2; }
Q="select signature, authenticated_exec, anon_exec, service_role_exec, writes, is_definer
   from public.security_grant_snapshot() order by 1"
psql "$DB_A" -AtF'|' -c "$Q" > /tmp/w2-a.txt
psql "$DB_B" -AtF'|' -c "$Q" > /tmp/w2-b.txt
echo "== الحيّة (A) =="; wc -l < /tmp/w2-a.txt
echo "== المستودع (B) =="; wc -l < /tmp/w2-b.txt
echo
echo "== دالة موجودة في الاتنين و grant مختلف =="
join -t'|' -j1 <(sort /tmp/w2-a.txt) <(sort /tmp/w2-b.txt) \
 | awk -F'|' '$2!=$7||$3!=$8||$4!=$9||$5!=$10{printf "%-55s حيّة[auth=%s anon=%s svc=%s] مستودع[auth=%s anon=%s svc=%s]\n",$1,$2,$3,$4,$7,$8,$9}'
echo
echo "== في الحيّة بس =="; join -t'|' -v1 -j1 <(sort /tmp/w2-a.txt) <(sort /tmp/w2-b.txt) | cut -d'|' -f1
echo "== في المستودع بس =="; join -t'|' -v2 -j1 <(sort /tmp/w2-a.txt) <(sort /tmp/w2-b.txt) | cut -d'|' -f1
