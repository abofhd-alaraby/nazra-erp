-- Verification for 20261205000600_document_numbering_counters.sql
--
-- Part A runs in a single session inside a transaction that is rolled back: it
-- checks the format, the sequence and the tenant isolation.
-- Part B needs real parallel connections, which a single transaction cannot
-- provide: it uses a throwaway prefix (ZZTEST) and a throwaway tenant, and
-- deletes exactly those counter rows afterwards. Run it with
-- document_numbering_concurrency_test.sh, or by hand as described in Part B.
--
-- Nothing here touches a document table or a real prefix.

-- ---------------------------------------------------------------------------
-- Part A — single session, fully rolled back
-- ---------------------------------------------------------------------------
begin;

do $a$
declare
  v_a  text[];
  v_b  text[];
  v_c  text[];
  t1   constant uuid := '00000000-0000-0000-0000-0000000000a1';
  t2   constant uuid := '00000000-0000-0000-0000-0000000000a2';
begin
  select array_agg(public.next_doc_number(t1, 'ZZT', 2026) order by g)
    into v_a from generate_series(1, 10) g;

  if array_length(v_a, 1) <> 10 then
    raise exception 'A failed: expected 10 numbers, got %', array_length(v_a, 1);
  end if;
  if (select count(distinct x) from unnest(v_a) x) <> 10 then
    raise exception 'A failed: duplicate values in a single session';
  end if;
  if v_a[1] <> 'ZZT-2026-00001' or v_a[10] <> 'ZZT-2026-00010' then
    raise exception 'A failed: sequence is % .. %, expected ZZT-2026-00001 .. ZZT-2026-00010', v_a[1], v_a[10];
  end if;

  -- second tenant must start at 1, not continue the first tenant's sequence
  select array_agg(public.next_doc_number(t2, 'ZZT', 2026) order by g)
    into v_b from generate_series(1, 3) g;
  if v_b[1] <> 'ZZT-2026-00001' or v_b[3] <> 'ZZT-2026-00003' then
    raise exception 'A failed: tenant isolation broken, tenant 2 got % .. %', v_b[1], v_b[3];
  end if;

  -- a new year starts at 1 again for the same tenant and prefix
  select array_agg(public.next_doc_number(t1, 'ZZT', 2027) order by g)
    into v_c from generate_series(1, 2) g;
  if v_c[1] <> 'ZZT-2027-00001' then
    raise exception 'A failed: year rollover broken, got %', v_c[1];
  end if;

  raise notice 'A passed: tenant1 % .. %, tenant2 % .. %, next year %',
    v_a[1], v_a[10], v_b[1], v_b[3], v_c[1];
end
$a$;

rollback;

-- After the rollback the throwaway counters must be gone: the function's work is
-- transactional like any other insert.
select count(*) as zzt_rows_left_behind
  from public.document_counters
 where prefix = 'ZZT';

-- ---------------------------------------------------------------------------
-- Part B — 12 parallel sessions (each its own transaction, committed)
--
-- Every session runs exactly this, through its own connection, with
-- TENANT = 00000000-0000-0000-0000-0000000000b1 and PREFIX = ZZTEST:
--
--   begin;
--   select public.next_doc_number('<TENANT>', 'ZZTEST', 2026);
--   commit;
--
-- then:
--
--   select count(*)                   as counter_rows,
--          min(last_value)            as min_value,
--          max(last_value)            as max_value
--     from public.document_counters
--    where tenant_id = '<TENANT>' and prefix = 'ZZTEST';
--
-- Pass condition: counter_rows = 1, min_value = 1, max_value = 12.
-- Anything else means two sessions shared a number.
--
-- Cleanup, always:
--   delete from public.document_counters where prefix = 'ZZTEST';
-- ---------------------------------------------------------------------------

select 'Part B: run the 12 parallel sessions as described above, then delete the ZZTEST counter rows' as instruction;
