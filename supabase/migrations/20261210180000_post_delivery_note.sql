-- 20261210180000_post_delivery_note.sql · sha256(lines 2..N) = f0cbade659c583d34a3d218ef878dd889b4e13ca7776023f46013a6062f4a564
--
-- repo_sync: public.post_delivery_note(uuid) — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

CREATE OR REPLACE FUNCTION public.post_delivery_note(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _warnings int;
  _journal_res jsonb;
BEGIN
  PERFORM set_config('app.writer', 'post_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status NOT IN ('draft','in_transit') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.delivery_note_items WHERE delivery_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.delivery_notes
    SET status = 'delivered', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_delivery_note(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  SELECT COUNT(*) INTO _warnings FROM public.sync_logs
  WHERE table_name = 'delivery_notes' AND operation = 'stock_warning' AND record_id = p_id
    AND created_at > now() - interval '5 seconds';

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number,
          (_journal_res->>'journal_id')::uuid,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'success' END,
          _journal_res->>'reason',
          (_journal_res->>'total_cost')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id, 'items_processed', _items_count,
                            'stock_warnings', _warnings, 'journal', _journal_res);
END $function$;

do $v$
declare v text; n int; acl text; ex boolean;
begin
  select md5(p.prosrc), octet_length(p.prosrc),
         coalesce(array_to_string(p.proacl, ' | '), '<default: PUBLIC EXECUTE>'),
         has_function_privilege('public.post_delivery_note(uuid)', 'EXECUTE')
    into v, n, acl, ex
    from pg_proc p where p.oid = 'public.post_delivery_note(uuid)'::regprocedure;
  raise notice 'ACL %: current_user=% session_user=% has_function_privilege=% proacl=%', 'public.post_delivery_note(uuid)', current_user, session_user, ex, acl;
  if v is distinct from 'dc4f91479da113a8ed92f417df86c3dc' then
    raise exception 'VERIFY public.post_delivery_note(uuid): md5(prosrc) = % (expected dc4f91479da113a8ed92f417df86c3dc)', coalesce(v, 'MISSING');
  end if;
  if n is distinct from 2814 then
    raise exception 'VERIFY public.post_delivery_note(uuid): octet_length = % (expected 2814)', n;
  end if;
  raise notice 'VERIFY ok: public.post_delivery_note(uuid) body == published (md5 %, % bytes)', v, n;
end
$v$;

COMMIT;
