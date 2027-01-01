-- Catalog dump for the sync generator. Definitions only: no table rows are read.
-- Usage: psql "$DSN" -At -F '	' -f scripts/db/dump-catalog.sql > prod.tsv
select n.nspname || '.' || p.proname,
       pg_get_function_identity_arguments(p.oid),
       length(p.prosrc),
       md5(p.prosrc),
       p.prosecdef
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public', 'private') and p.prokind = 'f'
order by 1, 2;
