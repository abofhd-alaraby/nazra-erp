-- 20261210330000_block_direct_status_writes.sql · sha256(lines 2..N) = 2ae6660eb25c0062b89c05d66b60e6291014279db3fb9c5e7663733fb25c409d
--
-- block_direct_status_writes — منع تغيير status مباشرة على مستندي المخزون.
--
-- العيب المقاس على نسخة من المنشورة: `authenticated` عنده UPDATE على عمود status،
-- و`UPDATE delivery_notes SET status='delivered'` بينفّذ: المخزون بيتحرك (تريجر
-- apply_dn_stock_on_post / apply_gr_stock_on_post) و**صفر قيود**، والصف بيفضل posted_at = NULL.
--
-- الحزمة ثلاث طبقات:
--   ١) الكود: post_goods_receipt بقت تضبط app.writer (كانت الوحيدة من الأربع اللي مش بتضبطه).
--   ٢) الصلاحية: سحب UPDATE على الجدولين من authenticated و anon، وإعادة منح UPDATE على
--      أعمدة الترويسة بس — بدون status و posted_at و posted_by.
--   ٣) الحارس: BEFORE UPDATE OF status بيرفض أي تغيير حالة من دور عميل.
--
-- **ليه الحارس مابيعتمدش على app.writer لوحده:** أي عميل يقدر ينادي
-- set_config('app.writer', 'post_delivery_note', true) بنفسه، فالشرط ده قابل للتزوير.
-- الشرط الفعلي هو current_user، والحارس **SECURITY INVOKER** عن قصد: جوّه دالة
-- SECURITY DEFINER الـcurrent_user بيبقى المالك، فالحارس كان هيعدّي كل حاجة (اتقاس وفشل كده أول مرة).
-- الشرط الفعلي هو current_user: الدوال الأربع اللي بتغيّر الحالة كلها SECURITY DEFINER
-- (post_delivery_note · post_goods_receipt · cancel_delivery_note · cancel_goods_receipt)
-- فبتشتغل بصلاحية المالك، والعميل بيشتغل كـauthenticated. service_role داخل كمان
-- لأن مفيش أي edge function بتكتب الحالة مباشرة (جرد supabase/functions = صفر).
--
-- كاشف للمستندات اللي عدّت من غير ترحيل (يشتغل كاستعلام فحص، مش جزء من التريجر):
--   select id, delivery_number, status, posted_at from public.delivery_notes
--    where status in ('delivered','cancelled') and posted_at is null;
--   select id, receipt_number, status, posted_at from public.goods_receipts
--    where status in ('posted','cancelled') and posted_at is null;

BEGIN;

-- ١) الكود أولاً
--
-- repo_sync: public.post_goods_receipt(uuid) — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _journal_res jsonb;
  _journal_id uuid;
BEGIN
  PERFORM set_config('app.writer', 'post_goods_receipt', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN RETURN jsonb_build_object('success', false, 'error', 'no_items'); END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.goods_receipts
    SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_goods_receipt(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  _journal_id := (_journal_res->>'journal_id')::uuid;

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, _journal_id,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'success' END,
          _journal_res->>'reason',
          (_journal_res->>'total')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id,
    'items_processed', _items_count, 'journal', _journal_res);
END $function$;

-- ٣) الحارس
create or replace function private.guard_posting_status()
returns trigger
language plpgsql
set search_path = pg_catalog, public, pg_temp
as $g$
declare
  v_role text := current_user;
begin
  if new.status is distinct from old.status
     and v_role in ('authenticated', 'anon', 'service_role') then
    raise exception 'DIRECT_STATUS_WRITE: تغيير حالة % من % لـ% ممنوع من غير دالة الترحيل',
      tg_table_name, old.status, new.status
      using errcode = '42501',
        hint = 'استخدم post_delivery_note / post_goods_receipt / cancel_delivery_note / cancel_goods_receipt.';
  end if;
  return new;
end
$g$;

drop trigger if exists trg_guard_posting_status on public.delivery_notes;
create trigger trg_guard_posting_status
  before update of status on public.delivery_notes
  for each row execute function private.guard_posting_status();

drop trigger if exists trg_guard_posting_status on public.goods_receipts;
create trigger trg_guard_posting_status
  before update of status on public.goods_receipts
  for each row execute function private.guard_posting_status();

-- ٢) الصلاحية: سحب UPDATE الكامل ثم منح أعمدة الترويسة فقط
revoke update on public.delivery_notes from authenticated, anon;
grant update (delivery_number, sales_order_id, invoice_id, customer_id, warehouse_id, delivery_date, notes)
  on public.delivery_notes to authenticated;

revoke update on public.goods_receipts from authenticated, anon;
grant update (receipt_number, purchase_order_id, supplier_id, warehouse_id, received_date, notes)
  on public.goods_receipts to authenticated;

-- تحقق: الصلاحية اتسحبت من status، والحارس موجود على الجدولين
do $v$
declare a1 boolean; a2 boolean; n int;
begin
  a1 := has_column_privilege('authenticated','public.delivery_notes','status','UPDATE');
  a2 := has_column_privilege('authenticated','public.goods_receipts','status','UPDATE');
  select count(*) into n from pg_trigger where tgname='trg_guard_posting_status' and not tgisinternal;
  raise notice 'ACL: current_user=% authenticated_status_update(dn)=% (gr)=% guards=%', current_user, a1, a2, n;
  if a1 or a2 then raise exception 'VERIFY: authenticated still has UPDATE on status'; end if;
  if n <> 2 then raise exception 'VERIFY: guards installed = %', n; end if;
end
$v$;

COMMIT;
