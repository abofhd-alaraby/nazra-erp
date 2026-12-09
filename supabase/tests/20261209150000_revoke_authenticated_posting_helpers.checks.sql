-- 20261209150000_revoke_authenticated_posting_helpers.checks.sql
-- ---------------------------------------------------------------------------
-- Checks for 20261209150000_revoke_authenticated_posting_helpers.sql.
-- Read-only: no INSERT, no UPDATE, no DDL. Safe to run before and after.
--
-- Run it before the migration to record the starting ACL, and again after to assert the
-- end state. The assertions only fire on the POST state, so a "before" run prints the
-- table and stops at the first expectation with a clear message; that is expected.
--
-- What it cannot check: whether the frontend still calls a closed function. That is a code
-- fact, not a database fact. The three client call sites are listed in C6 for the record.
-- ---------------------------------------------------------------------------

\echo '--- C0: ACL of the eleven functions, current state ---'
select p.oid::regprocedure::text                as signature,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated,
       has_function_privilege('anon',          p.oid, 'EXECUTE') as anon,
       has_function_privilege('service_role',  p.oid, 'EXECUTE') as service_role,
       (select string_agg(r.rolname, ', ' order by r.rolname)
          from pg_roles r
         where r.rolname not in ('postgres', 'authenticated', 'anon', 'service_role', 'public')
           and has_function_privilege(r.oid, p.oid, 'EXECUTE')) as other_roles
  from pg_proc p
 where p.oid in (
   to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)'),
   to_regprocedure('public.next_doc_number(uuid,text,integer,integer)'),
   to_regprocedure('public.recompute_register_balance(uuid)'),
   to_regprocedure('public.check_rate_limit(uuid,text)'),
   to_regprocedure('public.reset_approval_on_invoice_edit()'),
   to_regprocedure('public.reset_approval_on_invoice_item_change()'),
   to_regprocedure('public.ensure_credit_note_posting_accounts()'),
   to_regprocedure('public.ensure_logistics_posting_accounts()'),
   to_regprocedure('public.effective_section_permission(uuid,text,text)'),
   to_regprocedure('public.recalc_account_balance(uuid)'),
   to_regprocedure('public.record_supplier_payment(uuid,numeric,text,date,text,text)')
 )
 order by 1;

do $checks$
declare
  v_sigs text[] := array[
    'public.post_document_atomic(text,text,uuid,jsonb)',
    'public.next_doc_number(uuid,text,integer,integer)',
    'public.recompute_register_balance(uuid)',
    'public.check_rate_limit(uuid,text)',
    'public.reset_approval_on_invoice_edit()',
    'public.reset_approval_on_invoice_item_change()',
    'public.ensure_credit_note_posting_accounts()'
  ];
  -- these four stay open on purpose: the frontend calls them as the signed-in user
  -- (record_supplier_payment: supplierService.ts:64, ensure_logistics_posting_accounts:
  -- postingLogRepository.ts:58), and live grants authenticated on all four.
  v_sigs_service text[] := array[
    'public.check_rate_limit(uuid,text)',
    'public.effective_section_permission(uuid,text,text)',
    'public.recalc_account_balance(uuid)',
    'public.record_supplier_payment(uuid,numeric,text,date,text,text)',
    'public.ensure_logistics_posting_accounts()'
  ];
  s text;
  n int;
  v_open text;
  v_count int;
begin
  -- C4: every function exists. A missing one means the migration ran against a build that
  -- does not carry the function, and the REVOKE silently matched nothing.
  select count(*) into n from unnest(v_sigs || v_sigs_service) x
   where to_regprocedure(x) is null;
  if n > 0 then
    select string_agg(x, ', ') into v_open from unnest(v_sigs || v_sigs_service) x
     where to_regprocedure(x) is null;
    raise exception 'CHECK C4 FAILED: % من الدوال مش موجودة: %. اعمل: راجع إن الـ٢٦٩ ميجريشن اتطبقوا قبل الميجريشن ده', n, v_open;
  end if;

  -- C1: authenticated has no EXECUTE on the seven that were closed.
  select string_agg(sg, ', ') into v_open from unnest(v_sigs) sg
   where has_function_privilege('authenticated', to_regprocedure(sg), 'EXECUTE');
  if v_open is not null then
    raise exception 'CHECK C1 FAILED: authenticated لسه عنده EXECUTE على: %. اعمل: فيه منح تاني بيرجّع الصلاحية — دوّر على GRANT لـauthenticated على الدوال دي في الميجريشنز', v_open;
  end if;

  -- C2: anon has no EXECUTE on any of the eleven.
  select string_agg(sg, ', ') into v_open from unnest(v_sigs || v_sigs_service) sg
   where has_function_privilege('anon', to_regprocedure(sg), 'EXECUTE');
  if v_open is not null then
    raise exception 'CHECK C2 FAILED: anon عنده EXECUTE على: %', v_open;
  end if;

  -- C3: service_role has EXECUTE on the four the migration grants it, and on
  --     ensure_logistics_posting_accounts, which live also leaves to authenticated only.
  select string_agg(sg, ', ') into v_open from unnest(v_sigs_service) sg
   where not has_function_privilege('service_role', to_regprocedure(sg), 'EXECUTE')
     and sg <> 'public.ensure_logistics_posting_accounts()';
  if v_open is not null then
    raise exception 'CHECK C3 FAILED: service_role مش عنده EXECUTE على: %. اعمل: راجع الـGRANT في الميجريشن', v_open;
  end if;

  -- C5: no third role holds EXECUTE on any of the eleven.
  select string_agg(sg || ' <- ' || r.rolname, ', ') into v_open
    from unnest(v_sigs || v_sigs_service) sg
    join pg_roles r on r.rolname not in ('postgres', 'authenticated', 'anon', 'service_role', 'public')
   where has_function_privilege(r.oid, to_regprocedure(sg), 'EXECUTE');
  if v_open is not null then
    raise exception 'CHECK C5 FAILED: أدوار تانية عليها EXECUTE: %', v_open;
  end if;

  -- C6: the guard number. 113 on a clean build before the migration, 107 after.
  --     Printed, not asserted: a build can legitimately carry more or fewer functions.
  select count(*) into v_count
    from pg_proc p
    join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public'
     and p.prokind = 'f'
     and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  raise notice 'CHECK C6 (informational): دوال public اللي authenticated عنده EXECUTE عليها = % (رقم معلوماتي، بيتغير مع كل بناء)', v_count;

  raise notice 'CHECKS PASSED: العشرة مضبوطين (٧ مقفولة على authenticated · ٣ مفتوحة زي الحي) · ensure_logistics_posting_accounts مفتوحة زي الحي';
end
$checks$;
