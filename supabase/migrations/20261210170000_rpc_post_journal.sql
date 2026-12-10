-- 20261210170000_rpc_post_journal.sql · sha256(lines 2..N) = 9c8c5fc2f93137978dbe501f7a1df3e79286366a7c9ceac81ab7142708f06564
--
-- ترحيل قيد محاسبي عبر RPC واحدة بدل تحديث مباشر على الجدول.
--
-- السبب: src/lib/repositories/journalRepository.ts (postJournal) كان بيعمل
-- `update public.journals set is_posted = true` من المتصفح. التحديث ده بيتخطى أي محرك ذرّي،
-- ومش بيتحقق من وجود سطور، وكان بيعتمد على RLS + trigger. الدالة دي بتعمل الترحيل في جملة
-- واحدة بعد فحص السطور والتوازن، وبتقرأ الصف بـFOR UPDATE عشان تمنع تعارض متزامن.
--
-- الحارس `journals_posted_requires_lines` (ملف 20261210160000) بيفضل ظهر أخير لكل المسارات.
--
-- المنح: `authenticated` و`service_role` — مش `public` ومش `anon`. التطبيق بيناديها بكلاينت
-- المستخدم، فلو اتقفلت على service_role بس المسار هيقف. الفحص جوه الدالة بيغطي الصلاحية.
-- التحقق الداخلي: check_section_permission(user,'accounting','edit') + فحص المستأجر.

BEGIN;

create or replace function public.post_journal(_journal_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
DECLARE
  v_user   uuid := auth.uid();
  v_tenant uuid := public.get_current_tenant();
  v_number text;
  v_posted boolean;
  v_lines  int;
  v_debit  numeric;
  v_credit numeric;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED: لازم مستخدم مسجّل'
      USING ERRCODE = '42501';
  END IF;

  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: مفيش شركة مرتبطة بالمستخدم'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.check_section_permission(v_user, 'accounting', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: ترحيل القيد محتاج صلاحية تعديل في المحاسبة'
      USING ERRCODE = '42501';
  END IF;

  SELECT j.journal_number, j.is_posted
    INTO v_number, v_posted
    FROM public.journals j
   WHERE j.id = _journal_id
     AND j.tenant_id = v_tenant
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'JOURNAL_NOT_FOUND: مفيش قيد بالمعرّف % في شركتك', _journal_id
      USING ERRCODE = 'P0002';
  END IF;

  IF v_posted THEN
    RETURN jsonb_build_object('success', true, 'already_posted', true,
                              'journal_id', _journal_id, 'journal_number', v_number);
  END IF;

  SELECT count(*), COALESCE(sum(je.debit_amount), 0), COALESCE(sum(je.credit_amount), 0)
    INTO v_lines, v_debit, v_credit
    FROM public.journal_entries je
   WHERE je.journal_id = _journal_id;

  IF v_lines < 2 THEN
    RAISE EXCEPTION 'JOURNAL_NEEDS_TWO_LINES: القيد % عنده % سطر — لازم سطرين على الأقل',
      COALESCE(v_number, _journal_id::text), v_lines
      USING ERRCODE = 'P0001';
  END IF;

  IF v_debit <> v_credit OR v_debit <= 0 THEN
    RAISE EXCEPTION 'JOURNAL_NOT_BALANCED: القيد % — المدين % والدائن %',
      COALESCE(v_number, _journal_id::text), v_debit, v_credit
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.journals
     SET is_posted = true,
         posted_at = now(),
         total_debit = v_debit,
         total_credit = v_credit
   WHERE id = _journal_id
     AND tenant_id = v_tenant;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id,
                            'journal_number', v_number, 'lines', v_lines, 'total', v_debit);
END;
$function$;

revoke all on function public.post_journal(uuid) from public;
revoke all on function public.post_journal(uuid) from anon;
grant execute on function public.post_journal(uuid) to authenticated;
grant execute on function public.post_journal(uuid) to service_role;

do $v$
declare v int;
begin
  select count(*) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'post_journal'
     and pg_get_function_identity_arguments(p.oid) = '_journal_id uuid';
  if v <> 1 then
    raise exception 'VERIFY post_journal: function count = %', v;
  end if;

  select count(*) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'post_journal' and p.prosecdef;
  if v <> 1 then
    raise exception 'VERIFY post_journal: not SECURITY DEFINER';
  end if;

  if has_function_privilege('anon', 'public.post_journal(uuid)'::regprocedure, 'EXECUTE') then
    raise exception 'VERIFY post_journal: anon can execute it';
  end if;

  if not has_function_privilege('authenticated', 'public.post_journal(uuid)'::regprocedure, 'EXECUTE') then
    raise exception 'VERIFY post_journal: authenticated cannot execute it';
  end if;

  raise notice 'VERIFY ok: post_journal(uuid) is SECURITY DEFINER, anon blocked, authenticated allowed';
end
$v$;

COMMIT;
