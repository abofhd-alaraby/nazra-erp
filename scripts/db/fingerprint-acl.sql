-- Function fingerprint that includes the ACL. The old fingerprint hashed the body
-- only, so a package that dropped and recreated a function could widen its
-- privileges and still read as "unchanged".
--
-- Usage: psql "$DSN" -f scripts/db/fingerprint-acl.sql
select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as fn,
       length(p.prosrc) as body_len,
       md5(p.prosrc) as body_md5,
       p.prosecdef as definer,
       coalesce(array_to_string(p.proacl, ' , '), '(default)') as acl,
       md5(length(p.prosrc)::text || md5(p.prosrc) || p.prosecdef::text
           || coalesce(array_to_string(p.proacl, ','), '(default)')) as fingerprint_with_acl
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public', 'private') and p.prokind = 'f'
order by 1;
