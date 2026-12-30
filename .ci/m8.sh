#!/usr/bin/env bash
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
DB_URL=$(npx --yes supabase@2 status -o env | sed -n 's/^DB_URL="\(.*\)"$/\1/p')
[ -z "$DB_URL" ] && { echo "no DB_URL"; exit 2; }
echo "########## fixtures ##########"
psql "$DB_URL" -v ON_ERROR_STOP=0 -f .ci/m8.sql

echo "########## (4) concurrency: two sessions, same slug, at the same time ##########"
BEFORE=$(psql "$DB_URL" -At -c "select count(*) from public.tenants")
SETUP="select set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006',false); select set_config('request.jwt.claims','{\"sub\":\"ffffffff-0000-0000-0000-000000000006\",\"role\":\"authenticated\"}',false);"
( psql "$DB_URL" -At -c "$SETUP select public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','Race A','Owner One','h11-race',14);" > /tmp/race1.out 2>&1 ) &
P1=$!
( psql "$DB_URL" -At -c "$SETUP select public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','Race B','Owner Two','h11-race',14);" > /tmp/race2.out 2>&1 ) &
P2=$!
wait $P1; wait $P2
AFTER=$(psql "$DB_URL" -At -c "select count(*) from public.tenants")
echo "session 1 -> $(tr -d '\n' < /tmp/race1.out | tail -c 260)"
echo "session 2 -> $(tr -d '\n' < /tmp/race2.out | tail -c 260)"
echo "tenants: $BEFORE -> $AFTER (delta $((AFTER-BEFORE)))"
echo "rows with slug like h11-race%: $(psql "$DB_URL" -At -c "select count(*) from public.tenants where slug like 'h11-race%'")"
echo "distinct slugs: $(psql "$DB_URL" -At -c "select string_agg(slug, ', ') from public.tenants where slug like 'h11-race%'")"

echo "########## (3a) live check_financial_limit vs 20261228174500_h03b_limits_wired.sql ##########"
psql "$DB_URL" -At -c "select pg_get_function_identity_arguments(p.oid)||'|||'||pg_get_functiondef(p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='check_financial_limit' order by 1" > /tmp/live_fin.txt
python3 - <<'PY'
import re
live=open('/tmp/live_fin.txt').read().splitlines()
base=open('supabase/migrations/20261228174500_h03b_limits_wired.sql').read()
# split baseline into function blocks by header
parts=re.split(r'(?i)create or replace function public\.check_financial_limit', base)[1:]
blocks=[]
for p in parts:
    # signature up to end of line
    nl=p.find('\n'); sig=p[:nl]
    rest=p[nl:]
    # body ends at the first line that is exactly $$; or $function$; or $fn$;
    end=len(rest)
    for m in re.finditer(r'\n\s*(\$\w*\$)\s*;\s*\n', rest):
        end=m.start(); break
    blocks.append((sig.strip(), rest[:end]))
def norm(s):
    out=[]
    for l in s.splitlines():
        l=re.sub(r'\s+',' ',l).strip()
        if not l or l.startswith('--'): continue
        out.append(l)
    return out
print('baseline_blocks=%d live_defs=%d' % (len(blocks), len(live)))
for line in live:
    if '|||' not in line: continue
    args, ddl = line.split('|||',1)
    body=ddl.split('$function$')
    body = body[1] if len(body)>2 else (body[1] if len(body)>1 else '')
    ln=norm(body)
    key='_tenant' in args
    cand=[b for b in blocks if ('_tenant uuid' in b[0])==key]
    if not cand:
        print(f'  [{args}] no baseline block matched'); continue
    bn=norm(cand[0][1])
    added=[l for l in ln if l not in bn]
    removed=[l for l in bn if l not in ln]
    print(f'  [{args}] live={len(ln)} baseline={len(bn)} added={len(added)} removed={len(removed)}')
    for l in added[:8]: print('     +', l[:130])
    for l in removed[:8]: print('     -', l[:130])
PY
