-- =============================================================================
-- 20261225090000  audit_trail: the retention door is opened by the function,
--                 not by a GUC that any role can set.
--
-- WHAT v8 GOT WRONG (measured, not argued). A role that is a MEMBER of
-- nazra_retention and also holds DELETE on public.audit_trail could open the
-- guard itself:
--     set local nazra.audit_retention = 'on';
--     delete from public.audit_trail where ...;
-- Measured on a local restore of the 2026-12-25 03:38 snapshot: all 361 rows
-- deleted, no error raised. The v8 guard asked "is this session the owner or a
-- member of nazra_retention" and read a GUC the caller can set, so it could not
-- tell the purge function apart from anyone else. The identity test separated
-- member from non-member, not function from caller.
--
-- WHAT v9 DOES. The GUC is gone. The purge function writes one row for its own
-- transaction id into private.audit_retention_grant, a table no other role can
-- read or write, and the guard allows a DELETE only while that row exists. The
-- function deletes the row again before it returns, so the only window in which
-- a DELETE is allowed is the function's own statement. Nothing else in the
-- database writes that table, so nothing else can open the door.
--
-- WHY NOT "current_user = table owner" ALONE. Inside a SECURITY DEFINER caller
-- current_user is the owner, which would open the door for every owner-owned
-- definer function, not only for retention. Today no such function deletes
-- from tenants, but the v8 package deliberately refuses a cascaded hard DELETE
-- of a company, and that guarantee must not depend on nobody writing such a
-- function later. The marker names the one caller, not the owner class.
--
-- WHAT STAYS EXACTLY AS v8 HAD IT. UPDATE and TRUNCATE raise P0001 for every
-- role including the owner; a TRUNCATE ... CASCADE that reaches this table is
-- refused; INSERT redaction is untouched; authenticated keeps SELECT only;
-- nazra_retention keeps EXECUTE on the purge function and no table privileges.
--
-- Idempotent: safe to run twice.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. The grant table. Owner: postgres. No role other than the owner may read
--    or write it. It holds one row per transaction that is running the purge
--    function, and that row exists only for the length of that function call.
-- ---------------------------------------------------------------------------
create schema if not exists private;

create table if not exists private.audit_retention_grant (
  xid        xid8        primary key,
  pid        int         not null,
  created_at timestamptz not null default now()
);

revoke all on private.audit_retention_grant from public;
revoke all on private.audit_retention_grant from anon;
revoke all on private.audit_retention_grant from authenticated;
revoke all on private.audit_retention_grant from service_role;
revoke all on private.audit_retention_grant from nazra_retention;

comment on table private.audit_retention_grant is
  'One row per transaction currently running public.purge_old_audit_records(). Written and removed by that function only; read by public.audit_trail_append_only(). No role except the owner has any privilege on it.';

-- The table may already exist (a re-run, or a hand-made one). Verify its shape
-- and its owner here, with a message that says what is wrong, instead of letting
-- a different table fail later inside the guard at DELETE time.
do $shape$
declare
  v_cols  text;
  v_owner text;
  v_acl   aclitem[];
  v_relowner oid;
  v_want  constant text := 'xid:xid8:true,pid:integer:true,created_at:timestamp with time zone:true';
begin
  select string_agg(a.attname || ':' || format_type(a.atttypid, a.atttypmod) || ':' || a.attnotnull,
                    ',' order by a.attnum)
    into v_cols
    from pg_attribute a
   where a.attrelid = 'private.audit_retention_grant'::regclass
     and a.attnum > 0
     and not a.attisdropped;
  if v_cols is distinct from v_want then
    raise exception 'CHECK FAILED: private.audit_retention_grant has an unexpected shape: % (expected %)', v_cols, v_want;
  end if;

  if not exists (select 1
                   from pg_constraint k
                  where k.conrelid = 'private.audit_retention_grant'::regclass
                    and k.contype = 'p'
                    and pg_get_constraintdef(k.oid) = 'PRIMARY KEY (xid)') then
    raise exception 'CHECK FAILED: private.audit_retention_grant has no PRIMARY KEY (xid)';
  end if;

  -- The retention function inserts xid and pid and lets created_at default. If an
  -- existing table has lost that default, the shape would still look right and the
  -- purge would fail only when it runs. Check the default here.
  if not exists (select 1
                   from pg_attrdef d
                   join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
                  where d.adrelid = 'private.audit_retention_grant'::regclass
                    and a.attname = 'created_at'
                    and pg_get_expr(d.adbin, d.adrelid) = 'now()') then
    raise exception 'CHECK FAILED: private.audit_retention_grant.created_at has no DEFAULT now()';
  end if;

  -- Privileges are checked HERE, before any function is replaced: a table that is
  -- readable or writable by a client role must stop the migration while nothing has
  -- changed yet. (The apply is a single transaction anyway, so a later failure would
  -- also roll the replacement back; this ordering removes the question entirely.)
  -- relacl carries the owner's own entry once any REVOKE has been applied, so the
  -- test is "no grantee other than the owner" (grantee 0 is PUBLIC).
  select c.relacl, c.relowner into v_acl, v_relowner
    from pg_class c
   where c.oid = 'private.audit_retention_grant'::regclass;
  if v_acl is not null and exists (
       select 1 from aclexplode(v_acl) a where a.grantee <> v_relowner) then
    raise exception 'CHECK FAILED: private.audit_retention_grant grants to a role other than its owner: %', v_acl::text;
  end if;

  select pg_get_userbyid(c.relowner) into v_owner
    from pg_class c
   where c.oid = 'private.audit_retention_grant'::regclass;
  if v_owner is distinct from (select pg_get_userbyid(relowner)
                                 from pg_class
                                where oid = 'public.audit_trail'::regclass) then
    raise exception 'CHECK FAILED: private.audit_retention_grant is owned by %, not by the audit_trail owner', v_owner;
  end if;

  raise notice 'SHAPE OK: grant table owned by %, three columns, primary key on xid', v_owner;
end
$shape$;

-- ---------------------------------------------------------------------------
-- 2. The guard. SECURITY DEFINER so that it can read the grant table while the
--    caller cannot; the function body itself performs no write and no dynamic
--    SQL, and it always either returns OLD for the purge's own DELETE or
--    raises. Owner must be the table owner (checked at the end).
-- ---------------------------------------------------------------------------
create or replace function public.audit_trail_append_only()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
begin
  -- The single door: a DELETE is allowed only inside the retention function's
  -- own call, proven by a grant row for this transaction id and this backend.
  -- The row is written by public.purge_old_audit_records() and removed again
  -- before that function returns, so a caller cannot borrow it afterwards.
  --
  -- No GUC takes part in this decision. v8 read nazra.audit_retention, which
  -- any role can set with set_config / SET LOCAL, and that is the hole this
  -- package closes. TRUNCATE never takes this branch.
  if tg_op = 'DELETE'
     -- Lock 1, from v8: the session must be the table owner or a member of the
     -- dedicated retention role. This is what a client cannot fake, because
     -- session_user is not changed by SET ROLE or by a SECURITY DEFINER call.
     and (session_user = (select pg_get_userbyid(c.relowner)
                            from pg_class c
                           where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent,
          -- pg_has_role() with a NULL oid is NULL, so the gate refuses with its
          -- own exception instead of raising "role does not exist".
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     -- Lock 2, new in v9: the DELETE must be running inside the retention
     -- function's own call, proven by a grant row for this transaction id and
     -- this backend. The row is written only by that function and removed
     -- before it returns.
     and exists (select 1
                   from private.audit_retention_grant g
                  where g.xid = pg_current_xact_id()
                    and g.pid = pg_backend_pid())
  then
    return old;
  end if;

  -- P0001, not 42501: a caller must be able to tell the append-only refusal
  -- apart from a plain privilege refusal, which is what PostgreSQL raises with
  -- 42501. The two are different events.
  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = 'P0001',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(). A hard DELETE of a company is refused here '
                 'on purpose; archiving a company is a separate package.';
end;
$function$;

-- ---------------------------------------------------------------------------
-- 3. Retention keeps its one path, and it is the only writer of the grant.
--    Window unchanged: 365 days.
-- ---------------------------------------------------------------------------
create or replace function public.purge_old_audit_records()
 returns void
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
begin
  insert into private.audit_retention_grant (xid, pid)
  values (pg_current_xact_id(), pg_backend_pid())
  on conflict (xid) do nothing;

  delete from public.audit_trail
   where created_at < now() - interval '365 days';

  -- Removed before returning: the door is shut again for the rest of the
  -- caller's transaction, so a caller that runs purge() and then its own
  -- DELETE gets the guard, not the door.
  delete from private.audit_retention_grant
   where xid = pg_current_xact_id()
     and pid = pg_backend_pid();
end;
$function$;

-- ---------------------------------------------------------------------------
-- 4. Privileges: identical to v8, restated so a re-run cannot drift.
-- ---------------------------------------------------------------------------
revoke all on function public.audit_trail_append_only() from public;
revoke all on function public.audit_trail_append_only() from anon, authenticated, service_role;

revoke all on function public.purge_old_audit_records() from public;
revoke all on function public.purge_old_audit_records() from anon, authenticated, service_role;
grant execute on function public.purge_old_audit_records() to postgres;
grant execute on function public.purge_old_audit_records() to nazra_retention;

-- ---------------------------------------------------------------------------
-- 5. Self-checks: refuse to finish on a half-applied or mis-owned state.
-- ---------------------------------------------------------------------------
do $chk$
declare
  v_def   boolean;
  v_src   text;
  v_acl   aclitem[];
  v_relowner oid;
  v_owner_ok boolean;
  v_trig  int;
begin
  select p.prosecdef, p.prosrc
    into v_def, v_src
    from pg_proc p
   where p.oid = 'public.audit_trail_append_only()'::regprocedure;
  if not v_def then
    raise exception 'CHECK FAILED: the guard is not SECURITY DEFINER, so it cannot read the grant table';
  end if;
  -- Comments in the body may mention the old GUC by name; what must be absent
  -- is the call that reads it.
  if v_src like '%current_setting%' then
    raise exception 'CHECK FAILED: the guard still reads a settable GUC';
  end if;
  if v_src not like '%private.audit_retention_grant%' then
    raise exception 'CHECK FAILED: the guard does not read the grant table';
  end if;

  select p.prosrc like '%private.audit_retention_grant%'
    into v_src
    from pg_proc p
   where p.oid = 'public.purge_old_audit_records()'::regprocedure;
  if not coalesce(v_src::boolean, false) then
    raise exception 'CHECK FAILED: the purge function does not write the grant table';
  end if;

  select count(*) into v_trig
    from pg_trigger t
   where t.tgrelid = 'public.audit_trail'::regclass
     and not t.tgisinternal
     and t.tgname in ('audit_trail_no_update','audit_trail_no_delete','audit_trail_no_truncate','audit_trail_redact');
  if v_trig <> 4 then
    raise exception 'CHECK FAILED: expected 4 package triggers on audit_trail, found %', v_trig;
  end if;

  -- The guard is SECURITY DEFINER: it must be owned by the table owner, or it
  -- runs with privileges that cannot read the grant table.
  select (pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
    into v_owner_ok
    from pg_proc p, pg_class c
   where p.oid = 'public.audit_trail_append_only()'::regprocedure
     and c.oid = 'public.audit_trail'::regclass;
  if not v_owner_ok then
    raise exception 'CHECK FAILED: guard owner differs from table owner';
  end if;

  -- The retention function must be owned by the table owner as well. It is the
  -- definer caller of the DELETE, so a different owner would run the retention
  -- DELETE with an identity the guard does not recognise, and the grant it writes
  -- would belong to the wrong role. v8 carried this same requirement; reading the
  -- function body does not cover it, and neither does the guard's owner check.
  select (pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
    into v_owner_ok
    from pg_proc p, pg_class c
   where p.oid = 'public.purge_old_audit_records()'::regprocedure
     and c.oid = 'public.audit_trail'::regclass;
  if not v_owner_ok then
    raise exception 'CHECK FAILED: purge_old_audit_records owner differs from audit_trail owner';
  end if;
  if not (select p.prosecdef from pg_proc p
           where p.oid = 'public.purge_old_audit_records()'::regprocedure) then
    raise exception 'CHECK FAILED: purge_old_audit_records is not SECURITY DEFINER';
  end if;

  raise notice 'CHECK OK: grant table locked, guard reads it, 4 triggers present';
end
$chk$;
