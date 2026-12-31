#!/usr/bin/env bash
# يولّد لقطة دوال public المفتوحة (منح PUBLIC أو anon) من قاعدة فعلية.
# اللقطة **حالة مقاسة، مش اعتماد** — كل سطر معلّم UNREVIEWED.
#
# الاستخدام: scripts/audits/gen-acl-snapshot.sh <قاعدة> <اسم البناء>
#   مثال:    scripts/audits/gen-acl-snapshot.sh t_fresh FRESH > supabase/verification/01-invoices-core/acl_allowlist.txt
set -euo pipefail
cd "$(dirname "$0")/../.."
DB=${1:?اسم القاعدة}
BUILD=${2:?اسم البناء (FRESH أو EXPORT أو غيره)}
: "${PGHOST:?}"; : "${PGPORT:?}"; : "${PGUSER:?}"

psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$DB" -X -tA -q -c "
  select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
     and (p.proacl is null
          or exists (select 1 from aclexplode(p.proacl) e
                     left join pg_roles ro on ro.oid = e.grantee
                     where e.privilege_type = 'EXECUTE'
                       and (e.grantee = 0 or ro.rolname = 'anon')))
   order by 1" | awk -v b="$BUILD" 'NF { printf "%s\tUNREVIEWED\t%s\n", $0, b }'
