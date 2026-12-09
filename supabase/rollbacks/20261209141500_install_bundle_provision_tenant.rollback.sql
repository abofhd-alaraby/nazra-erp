-- 20261209141500_install_bundle_provision_tenant.rollback.sql
-- ---------------------------------------------------------------------------
-- Rollback for the install bundle. It undoes the CODE, and refuses to undo the DATA.
--
-- What it does
--   1. Drops the three functions the bundle creates: provision_tenant(),
--      provision_install_tenant(), verify_tenant_books().
--   2. Optionally restores EXECUTE to authenticated on the seven functions the bundle's
--      parity block closes. OFF by default: on the published database those grants never
--      existed, so restoring them would OPEN functions that live keeps closed. Turn it on
--      only on a database built from supabase/migrations, where the revokes did change
--      something.
--
-- What it deliberately does NOT do
--   * It does not release the chart of accounts, delete the tenant, the roles, the seeded
--     permission rows or the fiscal period. Once a journal entry is posted those rows are
--     referenced by journal_entries, and recalc_account_balance() refuses accounts that go
--     back to tenant_id NULL. The bundle header says the same thing. Undoing the data is a
--     separate, human decision with its own review.
--   * It does not re-create the 29 duplicate trg_set_tenant_id triggers, re-open
--     post_goods_receipt() to its repo body, or remove guard_payment_customer_matches_invoice().
--     Those are parity with the published database: undoing them would move the database
--     away from live, not back to a known state.
--   * It does not touch user_limit_overrides RLS or its two policies (harmless, and live
--     carries both).
-- ---------------------------------------------------------------------------
\set ON_ERROR_STOP on

begin;

do $rb$
declare
  -- set to true ONLY on a database built from supabase/migrations, never on the published one
  v_restore_authenticated boolean := false;
  v_journals int;
  v_fns      int;
begin
  -- refuse loudly if anyone left the flag on by accident on a database with real postings
  select count(*) into v_journals from public.journals;
  if v_journals > 0 and v_restore_authenticated then
    raise exception 'ROLLBACK REFUSED: القاعدة فيها % قيد مرحّل. إرجاع منح authenticated على دوال الترحيل بيفتح الباب على قاعدة فيها بيانات — قرار بشري مش سكربت', v_journals;
  end if;

  drop function if exists public.provision_install_tenant(text, text, text, int);
  drop function if exists public.provision_tenant(text, text, text, text, int, uuid);
  drop function if exists public.verify_tenant_books(uuid);

  select count(*) into v_fns from pg_proc
   where oid in (to_regprocedure('public.provision_tenant(text,text,text,text,int,uuid)'),
                 to_regprocedure('public.provision_install_tenant(text,text,text,int)'),
                 to_regprocedure('public.verify_tenant_books(uuid)'));
  if v_fns <> 0 then
    raise exception 'ROLLBACK FAILED: % من دوال الحزمة لسه موجودة', v_fns;
  end if;

  if v_restore_authenticated then
    grant execute on function public.post_document_atomic(text, text, uuid, jsonb) to authenticated;
    grant execute on function public.next_doc_number(uuid, text, integer, integer) to authenticated;
    grant execute on function public.recompute_register_balance(uuid) to authenticated;
    grant execute on function public.check_rate_limit(uuid, text) to authenticated;
    grant execute on function public.reset_approval_on_invoice_edit() to authenticated;
    grant execute on function public.reset_approval_on_invoice_item_change() to authenticated;
    grant execute on function public.ensure_credit_note_posting_accounts() to authenticated;
    raise notice 'ROLLBACK: منح authenticated رجعت على ٧ دوال (وضع بناء الريبو)';
  else
    raise notice 'ROLLBACK: منح authenticated ماتلمستش (الوضع الافتراضي، مطابق للمنشورة)';
  end if;

  raise notice 'ROLLBACK: دوال الحزمة التلاتة اتشالت. البيانات (المستأجر · الدليل · الأدوار · البنود · الفترة) زي ما هي';
end
$rb$;

commit;
