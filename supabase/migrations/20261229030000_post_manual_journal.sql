-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: a2a797c79e17f4bc527406f47ce3f823344331fcf3c6810745b90f6b8fdeda00

-- ============================================================================
-- post_manual_journal — ترحيل قيد يدوي في مسار ذري واحد
--
-- السبب: التطبيق بيرحّل القيد اليدوي بتحديث مباشر من العميل على public.journals
-- (journalRepository.postJournal). حزمة سحب الكتابة من authenticated على
-- journals بتخلي النداء ده يفشل بـ42501، فالمسار ده لازم يتقفل — بس مش قبل ما
-- يكون فيه بديل ذري. الميجريشن ده هو البديل.
--
-- الشكل: SECURITY DEFINER · search_path ثابت · الترحيل كله في معاملة واحدة
-- (is_posted + posted_at). كل رفض بيرجّع code صريح — مفيش نجاح كاذب.
--
-- الشروط الخمسة:
--   ١) فاعل: auth.uid() موجود، وشركة محددة (get_current_tenant()).
--   ٢) مفتاح صلاحية باسمه: accounting.manual_journal.
--      D-431 قرر إن القيد اليدوي مالهوش مستند، فمحتاج مفتاح خاص بيه. المفتاح
--      بيتزرع في permission_catalog في نفس الميجريشن ده — مفيش صلاحية محاسبية
--      عامة بتفتحه، عشان مفيش حد يكتب قيدًا حرًا بمجرد إنه يقدر ينشئ قيودًا.
--      **نتيجة عملية لازم تتقال:** effective_permission_item بترجّع
--      coalesce(role_permission_items.allowed,false)، فالمفتاح الجديد مقفول
--      افتراضيًا لكل دور مخصص لحد ما يتمنح. admin بيمرّ دايمًا (has_role
--      بترجّعه true قبل أي فحص). يعني بعد التنفيذ: admin بيرحّل، وأي دور تاني
--      محتاج منح صريح للمفتاح ده.
--   ٣) القيد موجود في شركة الجلسة، مقفول بـFOR UPDATE (مفيش ترحيل مزدوج).
--   ٤) فصل المهام: اللي أنشأ القيد مش هو اللي بيرحّله —
--      auth.uid() = journals.created_by ← رفض SELF_APPROVAL. محدش يعتمد قيده.
--      **admin بيمرّ من فحص الصلاحية بس مش من الفحص ده.** يعني شركة فيها مستخدم
--      واحد (الـadmin نفسه): يعمل قيد يدوي ومش هيعرف يترحّله أبدًا. قبل الحزمة
--      دي المسار كان شغال بالكتابة المباشرة، وبعدها بيقفل تمامًا على الشركة دي.
--      التسليم لازم يقول: الترحيل اليدوي محتاج مستخدمين اتنين على الأقل؛ شركة
--      بمستخدم واحد هتحتاج تضيف معتمد.
--   ٥) القيد draft، والفترة المحاسبية مفتوحة وتاريخ القيد جواها، والقيد متوازن.
--      فحص الفترة **جوه الدالة** بـis_period_closed، مش متوكّل على تريجر بره.
--
-- المنح: EXECUTE لـauthenticated بس. PUBLIC وanon مسحوبين.
-- مفيش تحكم معاملة: الرانر بيملك المعاملة.
-- ============================================================================

create or replace function public.post_manual_journal(_journal_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _uid       uuid := auth.uid();
  _tenant    uuid;
  _row       record;
  _period    record;
  _debit     numeric(15,2);
  _credit    numeric(15,2);
  _posted_at timestamptz;
begin
  -- مين كتب — صريح في السجلات
  perform set_config('app.writer', 'post_manual_journal', true);

  -- (١) فاعل
  if _uid is null then
    return jsonb_build_object('success', false, 'code', 'NOT_AUTHENTICATED',
                              'error', 'مفيش مستخدم في الجلسة — الترحيل محتاج فاعل');
  end if;

  _tenant := public.get_current_tenant();
  if _tenant is null then
    return jsonb_build_object('success', false, 'code', 'NO_TENANT',
                              'error', 'مفيش شركة محددة للجلسة');
  end if;

  -- (٢) صلاحية محاسبية
  if not public.check_permission_item('accounting.manual_journal') then
    return jsonb_build_object('success', false, 'code', 'INSUFFICIENT_PERMISSION',
                              'error', 'مفيش صلاحية «القيود اليدوية» للترحيل');
  end if;

  -- (٣) القيد مقفول
  select * into _row
    from public.journals
   where id = _journal_id and tenant_id = _tenant
   for update;

  if not found then
    return jsonb_build_object('success', false, 'code', 'NOT_FOUND',
                              'error', 'القيد مش موجود في الشركة دي');
  end if;

  -- (٤) فصل المهام — محدش يعتمد قيده.
  --     في شركة فيها محاسب واحد، الترحيل محتاج مدير (أو admin) يعمل النداء.
  if _row.created_by is not distinct from _uid then
    return jsonb_build_object('success', false, 'code', 'SELF_APPROVAL',
                              'error', 'مينفعش ترحّل قيد انت اللي أنشأته — محتاج معتمد تاني');
  end if;

  -- (٥) الحالة
  if _row.is_posted then
    return jsonb_build_object('success', false, 'code', 'ALREADY_POSTED',
                              'error', 'القيد مرحّل بالفعل', 'posted_at', _row.posted_at);
  end if;

  if _row.fiscal_period_id is null then
    return jsonb_build_object('success', false, 'code', 'NO_PERIOD',
                              'error', 'القيد مش مربوط بفترة محاسبية');
  end if;

  select id, start_date, end_date, is_closed into _period
    from public.fiscal_periods
   where id = _row.fiscal_period_id and tenant_id = _tenant;

  if not found then
    return jsonb_build_object('success', false, 'code', 'PERIOD_MISSING',
                              'error', 'الفترة المحاسبية بتاعة القيد مش موجودة في الشركة دي');
  end if;

  if _period.is_closed or public.is_period_closed(_tenant, _row.journal_date) then
    return jsonb_build_object('success', false, 'code', 'PERIOD_CLOSED',
                              'error', 'الفترة المحاسبية مقفولة — الترحيل مرفوض');
  end if;

  if _row.journal_date not between _period.start_date and _period.end_date then
    return jsonb_build_object('success', false, 'code', 'DATE_OUTSIDE_PERIOD',
                              'error', 'تاريخ القيد بره الفترة المحاسبية',
                              'journal_date', _row.journal_date,
                              'period_start', _period.start_date,
                              'period_end', _period.end_date);
  end if;

  select coalesce(sum(debit_amount), 0), coalesce(sum(credit_amount), 0)
    into _debit, _credit
    from public.journal_entries
   where journal_id = _journal_id;

  if _debit <= 0 then
    return jsonb_build_object('success', false, 'code', 'NO_ENTRIES',
                              'error', 'القيد مفيهوش بنود بمبالغ');
  end if;

  if _debit <> _credit then
    return jsonb_build_object('success', false, 'code', 'UNBALANCED',
                              'error', 'القيد غير متوازن',
                              'debit', _debit, 'credit', _credit);
  end if;

  update public.journals
     set is_posted = true,
         posted_at = now()
   where id = _journal_id
     and tenant_id = _tenant
     and is_posted = false
  returning posted_at into _posted_at;

  if _posted_at is null then
    -- حد تاني سبقنا بين القفل والـUPDATE
    return jsonb_build_object('success', false, 'code', 'ALREADY_POSTED',
                              'error', 'القيد اترحّل من نداء تاني في نفس اللحظة');
  end if;

  return jsonb_build_object('success', true, 'code', 'POSTED',
                            'journal_id', _journal_id,
                            'posted_at', _posted_at,
                            'total', _debit);
end
$fn$;

revoke all on function public.post_manual_journal(uuid) from public, anon;
grant execute on function public.post_manual_journal(uuid) to authenticated;

-- مفتاح الصلاحية المخصص (D-431) — بيترافق مع الدالة، مش بعده
insert into public.permission_catalog (key, section, label_ar, group_key, sensitive, enforcement, sort_order)
values ('accounting.manual_journal', 'accounting', 'القيود اليدوية', 'extra', false, 'app', 15)
on conflict (key) do nothing;

comment on function public.post_manual_journal(uuid) is
  'ترحيل قيد يدوي (draft → posted) في معاملة واحدة: مستأجر + مفتاح accounting.manual_journal (قرار D-431، مزرَّع في permission_catalog مع الميجريشن ده) + قيد مفتوح + فصل مهام (اللي أنشأ القيد مش اللي بيرحّله) + فترة مفتوحة + توازن. المفتاح مقفول افتراضيًا لكل دور مخصص لحد ما يتمنح؛ admin بيمرّ دايمًا. فصل المهام بيتطبق على admin كمان: الترحيل اليدوي محتاج مستخدمين اتنين على الأقل، وشركة بمستخدم واحد هتحتاج تضيف معتمد — وإلا القيد هيفضل draft.';

-- فحص البناء: الدالة موجودة، المنح صح، والرفض بكود صريح مش بنجاح كاذب.
do $probe$
declare _res jsonb;
begin
  if to_regprocedure('public.post_manual_journal(uuid)') is null then
    raise exception 'POST_MANUAL_JOURNAL_MISSING: الدالة مش موجودة بعد الإنشاء';
  end if;

  if has_function_privilege('anon', 'public.post_manual_journal(uuid)', 'EXECUTE') then
    raise exception 'POST_MANUAL_JOURNAL_GRANT: anon عنده EXECUTE — المفروض مسحوب';
  end if;

  if not has_function_privilege('authenticated', 'public.post_manual_journal(uuid)', 'EXECUTE') then
    raise exception 'POST_MANUAL_JOURNAL_GRANT: authenticated مش عنده EXECUTE';
  end if;

  if not exists (select 1 from public.permission_catalog
                  where key = 'accounting.manual_journal' and section = 'accounting') then
    raise exception 'POST_MANUAL_JOURNAL_CATALOG: مفتاح accounting.manual_journal مش في permission_catalog';
  end if;

  -- من غير جلسة مستخدم: رفض بكود صريح
  _res := public.post_manual_journal(gen_random_uuid());
  if coalesce((_res->>'success')::boolean, true) then
    raise exception 'POST_MANUAL_JOURNAL_PROBE: نداء بلا مستخدم رجّع نجاح — %', _res;
  end if;
  if _res->>'code' <> 'NOT_AUTHENTICATED' then
    raise exception 'POST_MANUAL_JOURNAL_PROBE: الرفض جه بكود % مش NOT_AUTHENTICATED', _res->>'code';
  end if;

  raise notice 'post_manual_journal: موجودة · المفتاح accounting.manual_journal مزروع · EXECUTE لـauthenticated بس · الرفض بلا مستخدم = NOT_AUTHENTICATED';
end $probe$;
