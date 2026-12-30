#!/usr/bin/env bash
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
[ -z "$DB_URL" ] && { echo "no DB_URL"; exit 2; }
H03=supabase/migrations/20261230050000_h03_platform_owner_acting_tenant.sql
RB=supabase/rollbacks/20261230050000_h03_platform_owner_acting_tenant_rollback.sql

echo "########## PHASE 1: build WITHOUT H03 (baseline definitions) ##########"
mv "$H03" /tmp/H03.keep
npx --yes supabase@2 db reset --yes > /tmp/r1.log 2>&1 || { echo "RESET1 FAILED"; tail -25 /tmp/r1.log; }
psql "$DB_URL" -f .ci/dump.sql > /tmp/base.fns 2>&1
mv /tmp/H03.keep "$H03"

echo "########## PHASE 2: build WITH H03 ##########"
npx --yes supabase@2 db reset --yes > /tmp/r2.log 2>&1 || { echo "RESET2 FAILED"; tail -25 /tmp/r2.log; }
psql "$DB_URL" -f .ci/dump.sql > /tmp/live.fns 2>&1

echo "########## (3a) check_financial_limit: live vs 20261228174500_h03b_limits_wired.sql ##########"
psql "$DB_URL" -At -c "select pg_get_functiondef(p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='check_financial_limit' order by pg_get_function_identity_arguments(p.oid)" > /tmp/live_fin.sql
python3 - <<'PY'
import re
live=open('/tmp/live_fin.sql').read()
base=open('supabase/migrations/20261228174500_h03b_limits_wired.sql').read()
def bodies(text):
    out=[]
    for m in re.finditer(r"check_financial_limit\(([^)]*)\)(.*?)\$function\$", text, re.S|re.I):
        args=m.group(1)
        seg=text[m.end():]
        end=seg.find('$function$')
        body=seg[:end]
        # normalize: drop comments and blank lines, collapse spaces
        lines=[re.sub(r'\s+',' ',l).strip() for l in body.splitlines()]
        lines=[l for l in lines if l and not l.startswith('--')]
        out.append((args.strip(), lines))
    return out
lb=bodies(live); bb=bodies(base)
print(f'live_defs={len(lb)} baseline_defs={len(bb)}')
for i,(args,lines) in enumerate(lb):
    match=next((b for b in bb if b[0].split()[0]==args.split()[0]), None)
    if not match:
        print(f'  [{args}] NO BASELINE MATCH'); continue
    bl=match[1]
    extra=[l for l in lines if l not in bl]
    missing=[l for l in bl if l not in lines]
    print(f'  [{args}] live_lines={len(lines)} base_lines={len(bl)} added={len(extra)} removed={len(missing)}')
    for l in extra[:6]: print('     + ', l[:120])
    for l in missing[:6]: print('     - ', l[:120])
PY

echo "########## (4) concurrency: two sessions, same slug, at the same time ##########"
BEFORE=$(psql "$DB_URL" -At -c "select count(*) from public.tenants")
( psql "$DB_URL" -At -c "select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006',false), set_config('request.jwt.claims','{\"sub\":\"ffffffff-0000-0000-0000-000000000006\",\"role\":\"authenticated\"}',false); select public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','Race A','Owner One','h10-race',14);" > /tmp/race1.out 2>&1 ) &
P1=$!
( psql "$DB_URL" -At -c "select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006',false), set_config('request.jwt.claims','{\"sub\":\"ffffffff-0000-0000-0000-000000000006\",\"role\":\"authenticated\"}',false); select public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','Race B','Owner Two','h10-race',14);" > /tmp/race2.out 2>&1 ) &
P2=$!
wait $P1; wait $P2
AFTER=$(psql "$DB_URL" -At -c "select count(*) from public.tenants")
echo "race session 1: $(tr -d '\n' < /tmp/race1.out | tail -c 300)"
echo "race session 2: $(tr -d '\n' < /tmp/race2.out | tail -c 300)"
echo "tenants: $BEFORE -> $AFTER (delta $((AFTER-BEFORE)))"
echo "rows with slug like h10-race%: $(psql "$DB_URL" -At -c "select count(*) from public.tenants where slug like 'h10-race%'")"

echo "########## (2)(3b)(5)(6) behaviour + acceptance ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/m7.sql
psql "$DB_URL" -v ON_ERROR_STOP=0 -f supabase/tests/h03_platform_session_acceptance.sql

echo "########## (7) rollback: apply inside one transaction, dump, roll back ##########"
DATA_BEFORE=$(psql "$DB_URL" -At -c "select (select count(*) from public.tenants)||'/'||(select count(*) from public.customers)||'/'||(select count(*) from public.user_roles)")
psql "$DB_URL" -q -c 'begin' -f "$RB" -f .ci/dump.sql -c 'rollback' > /tmp/rb.fns 2>&1
echo "rollback exit=$?"
grep -c "^=== " /tmp/rb.fns || true
DATA_AFTER=$(psql "$DB_URL" -At -c "select (select count(*) from public.tenants)||'/'||(select count(*) from public.customers)||'/'||(select count(*) from public.user_roles)")
echo "data rows tenants/customers/user_roles: $DATA_BEFORE -> $DATA_AFTER"
echo "--- diff: definitions after rollback vs the build without H03 ---"
diff <(grep -v '^=== ' /tmp/base.fns) <(grep -v '^=== ' /tmp/rb.fns) > /tmp/rb.diff 2>&1
if [ -s /tmp/rb.diff ]; then echo "DIFFERS:"; head -40 /tmp/rb.diff; else echo "IDENTICAL to the no-H03 build"; fi
