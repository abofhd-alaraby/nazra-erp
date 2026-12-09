-- 20261209150000_revoke_authenticated_posting_helpers.rollback.sql
-- ---------------------------------------------------------------------------
-- Rollback for 20261209150000_revoke_authenticated_posting_helpers.sql.
--
-- The migration narrows ten functions. What "undo" means depends on which database it ran on:
--
--   * published database: the seven were already service_role only, so the REVOKEs changed
--     nothing. Undoing them would OPEN seven functions that live keeps closed. Nothing to
--     restore except the three service_role grants.
--   * database built from supabase/migrations: the seven carried EXECUTE for authenticated
--     (20261204089000 granted it), so undoing them means granting it back.
--
-- So the flag below is off by default. Turn it on only on a database built from the repo,
-- and never on a database that holds posted journals.
-- ---------------------------------------------------------------------------
\set ON_ERROR_STOP on

begin;

do $rb$
declare
  -- true only on a database built from supabase/migrations
  v_restore_authenticated boolean := false;
  v_journals int;
  r text;
begin
  select count(*) into v_journals from public.journals;
  if v_journals > 0 and v_restore_authenticated then
    raise exception 'ROLLBACK REFUSED: القاعدة فيها % قيد مرحّل. إرجاع منح authenticated على دوال الترحيل بيفتح الباب على قاعدة فيها بيانات — قرار بشري مش سكربت', v_journals;
  end if;

  -- the three service_role grants the migration added
  revoke execute on function public.check_rate_limit(uuid, text) from service_role;
  revoke execute on function public.effective_section_permission(uuid, text, text) from service_role;
  revoke execute on function public.recalc_account_balance(uuid) from service_role;
  revoke execute on function public.record_supplier_payment(uuid, numeric, text, date, text, text) from service_role;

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

  -- ensure_logistics_posting_accounts was never touched by this migration, so nothing to do.
  raise notice 'ROLLBACK: منح service_role على ٤ دوال اتشالت';
end
$rb$;

commit;
