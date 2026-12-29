\set ON_ERROR_STOP on
-- nazra-membership-cleanup-v1 — ROLLBACK
-- ============================================================================
-- بيرجّع العضوية من الدفتر اللي اتكتب وقت التنفيذ (private.membership_cleanup_before).
-- الإرجاع بيستخدم اللقطة كاملة: jsonb_populate_record على نوع الجدول — اللي اتحفظ هو اللي بيترجع،
-- بأي عدد أعمدة، مش أعمدة مكتوبة بالإيد.
--
-- شروط الرجوع (كلها بترمي، مفيش «تقريب»):
--   ١) الحالة اللاحقة الدقيقة: الحساب عنده عضوية واحدة بالظبط، معرّفها 7fe9c2b7-…، و is_default=true،
--      و role='member'، و joined_at زي المقاس. لو الحالة اتغيّرت بعد الحزمة، الرجوع بيقف.
--   ٢) اللقطة: الأحدث افتراضيًا (بترتيب captured_at ثم run_id)، ويطبع run_id اللي استخدمه. لو المشغّل عايز
--      لقطة بعينها، يثبتها قبل التنفيذ:  select set_config('nz.rollback_run_id', '<uuid>', false);
--      صفر لقطة ⇒ مفيش «قبل». التثبيت على run_id مش موجود ⇒ رمي، مفيش تخمين.
--   ٣) بصمة الملف اللي كتبت اللقطة لازم تطابق الثابت _expected_migration_sha256 هنا.
--   ٤) التحديث مضيّق على الصف المعتمد بالمعرّف، مش على «كل الصفوف ما عدا الشركة».
--
-- توافقية: الرجوع **غير متوافق** مع أي قيد «عضوية واحدة لكل مستخدم» لو اتفعّل على user_tenants.
--   الرجوع بيرجّع عضوية تانية للحساب، فأي قيد من النوع ده هيرفض الإدخال. الفحص بيتم قبل أي كتابة،
--   ولو لقى القيد بيرمي برسالة صريحة بدل ما يفشل في نص الطريق.
--
-- الترتيب إلزامي: الافتراضية على العضوية الباقية ترجع false **قبل** الإدخال،
--   لأن user_tenants_one_default_per_user UNIQUE (user_id) WHERE is_default بيمنع افتراضيتين في نفس اللحظة.
--
-- سجلات التدقيق: تريجر audit_user_tenants_changes على user_tenants بيشتغل على INSERT بس (مقيس).
--   يعني: الحزمة (delete + update) ما بتولّدش سجل تدقيق، والرجوع (insert) بيولّد سجل واحد جديد.
--   السجلات القديمة ما بتتمسحش. أي سجل تدقيق اتعمل قبل أو بعد بيفضل موجود — الرجوع مش بيمسح تاريخ.
--
-- لا تحكم معاملات في الملف: الأداة بتنفّذه جوه معاملتها.
-- لحظة القياس المرجعية: 2026-12-29 12:39 / 12:56 / 13:45 (Africa/Cairo).
-- ============================================================================

do $rb$
declare
  _expected_migration_sha256 constant text := '2cfe1564dcbe2a7c4605b09f8dde45d40c9acace878be412e4d024e65570ae6c';
  _snap     jsonb;
  _snap_sha text;
  _n_snap   int;
  _run_id   uuid;
  _snap_at  timestamptz;
  _pin      text;
  _uid      uuid;
  _n_uid    int;
  _tenant   uuid := 'a0000000-0000-0000-0000-000000000001';
  _keep_id  uuid := '7fe9c2b7-45a1-4ae8-9465-acd084ee656a';
  _cur      public.user_tenants;
  _after    jsonb;
  _rc       int;
  _n        int;
  _def      int;
begin
  if to_regclass('private.membership_cleanup_before') is null then
    raise exception 'ROLLBACK_NO_BASELINE: private.membership_cleanup_before مش موجودة — مفيش «قبل» مسجّل، فالرجوع مش هيفترض';
  end if;

  -- ٤) الحساب بعدّاد = ١
  select count(*) into _n_uid from auth.users where email = 'reviewer@nazra-test.local';
  if _n_uid <> 1 then
    raise exception 'ROLLBACK_ABORTED: الإيميل بيرجع % صف في auth.users مش ١ — مفيش تغيير اتعمل', _n_uid;
  end if;
  select id into _uid from auth.users where email = 'reviewer@nazra-test.local';

  perform pg_advisory_xact_lock(hashtextextended('membership:' || _uid::text, 0));

  -- توافقية: مفيش قيد «عضوية واحدة» مفعّل
  if exists (
    select 1 from pg_index i
    where i.indrelid = 'public.user_tenants'::regclass
      and i.indisunique and i.indpred is null and i.indnkeyatts = 1
      and (select a.attname from pg_attribute a where a.attrelid = i.indrelid and a.attnum = i.indkey[0]) = 'user_id'
  ) then
    raise exception 'ROLLBACK_INCOMPATIBLE: فيه قيد فريد على user_id لوحده — الرجوع بيرجّع عضوية تانية، فالقيد هيرفضها. مفيش تغيير اتعمل';
  end if;

  -- ١) الحالة اللاحقة الدقيقة قبل أي كتابة
  select count(*) into _n from public.user_tenants where user_id = _uid;
  if _n <> 1 then
    raise exception 'ROLLBACK_STATE_MISMATCH: الحساب عنده % عضوية مش ١ — الحالة مش هي اللي الحزمة سابتها، مفيش تغيير اتعمل', _n;
  end if;

  select * into _cur from public.user_tenants where user_id = _uid for update;
  if _cur.id <> _keep_id then
    raise exception 'ROLLBACK_STATE_MISMATCH: العضوية الباقية معرّفها % مش المعتمد % — مفيش تغيير اتعمل', _cur.id, _keep_id;
  end if;
  if _cur.tenant_id <> 'b0000000-0000-0000-0000-000000000002'::uuid
     or _cur.role <> 'member' or _cur.is_default is not true then
    raise exception 'ROLLBACK_STATE_MISMATCH: العضوية الباقية اتغيّرت (tenant=%, role=%, is_default=%) — مفيش تغيير اتعمل',
      _cur.tenant_id, _cur.role, _cur.is_default;
  end if;
  if _cur.joined_at <> '2026-12-26T07:53:27.682638+00:00'::timestamptz then
    raise exception 'ROLLBACK_STATE_MISMATCH: joined_at للعضوية الباقية بقى % — مفيش تغيير اتعمل', _cur.joined_at;
  end if;

  -- ٢) اللقطة: المحددة صراحةً لو فيه تثبيت، وإلا الأحدث — ومعاها طباعة run_id اللي اتخدم
  _pin := nullif(current_setting('nz.rollback_run_id', true), '');

  select count(*) into _n_snap
    from private.membership_cleanup_before b
   where b.user_id = _uid and b.tenant_id = _tenant;

  if _n_snap = 0 then
    raise exception 'ROLLBACK_NO_BASELINE: مفيش لقطة للحساب على % — مفيش «قبل» مسجّل', _tenant;
  end if;

  if _pin is not null then
    select b.snapshot, b.file_sha256, b.run_id, b.captured_at
      into _snap, _snap_sha, _run_id, _snap_at
      from private.membership_cleanup_before b
     where b.user_id = _uid and b.tenant_id = _tenant and b.run_id = _pin::uuid;
    if not found then
      raise exception 'ROLLBACK_NO_BASELINE: مفيش لقطة بالـrun_id=% للحساب على % — مفيش تغيير اتعمل', _pin, _tenant;
    end if;
  else
    select b.snapshot, b.file_sha256, b.run_id, b.captured_at
      into _snap, _snap_sha, _run_id, _snap_at
      from private.membership_cleanup_before b
     where b.user_id = _uid and b.tenant_id = _tenant
     order by b.captured_at desc, b.run_id desc
     limit 1;
  end if;

  raise notice 'ROLLBACK: بيستخدم run_id=% captured_at=% من % لقطة متاحة (مثبتة يدويًا=%)',
    _run_id, _snap_at, _n_snap, (_pin is not null);

  if length(_expected_migration_sha256) <> 64 then
    raise exception 'ROLLBACK_ABORTED: بصمة الميجريشن المتوقعة مش مضبوطة في الثابت _expected_migration_sha256 — متكملش';
  end if;
  if _snap_sha <> _expected_migration_sha256 then
    raise exception 'ROLLBACK_ABORTED: اللقطة كتبتها نسخة ميجريشن ببصمة %، والمتوقع %. الرجوع مش هيعمل على نسخة مش معروفة',
      _snap_sha, _expected_migration_sha256;
  end if;

  -- ١) الافتراضية على العضوية الباقية ترجع false — صف واحد بالظبط، بالمعرّف المعتمد
  execute format('update public.user_tenants set is_default = false where id = %L and user_id = %L and is_default = true',
                 _keep_id, _uid);
  get diagnostics _rc = row_count;
  if _rc <> 1 then
    raise exception 'ROLLBACK_CHECK_FAILED: تصفير الافتراضية أثّر على % صف مش ١ — معاملة هتترجع', _rc;
  end if;

  -- ٢) إرجاع الصف من اللقطة كاملة
  execute format(
    'insert into public.user_tenants
     select * from jsonb_populate_record(null::public.user_tenants, %L::jsonb)',
    _snap);
  get diagnostics _rc = row_count;
  if _rc <> 1 then
    raise exception 'ROLLBACK_CHECK_FAILED: الإدخال أثّر على % صف مش ١ — معاملة هتترجع', _rc;
  end if;

  -- ٣) الصف الحالي لازم يطابق اللقطة بالكامل
  select to_jsonb(ut) into _after
    from public.user_tenants ut
   where ut.user_id = _uid and ut.tenant_id = _tenant;

  raise notice 'AFTER ROLLBACK: %', _after;

  if _after is distinct from _snap then
    raise exception 'ROLLBACK_MISMATCH: الصف بعد الرجوع مش مطابق للقطة. بعد=% قبل=%', _after, _snap;
  end if;

  -- فحص الحالة النهائية
  select count(*), count(*) filter (where is_default) into _n, _def
  from public.user_tenants where user_id = _uid;

  if _n <> 2 or _def <> 1 then
    raise exception 'ROLLBACK_CHECK_FAILED: الحساب رجع بـ% عضوية و% افتراضية (المتوقع ٢ و١)', _n, _def;
  end if;

  if (select tenant_id from public.user_tenants where user_id = _uid and is_default) <> _tenant then
    raise exception 'ROLLBACK_CHECK_FAILED: الافتراضية مش على الشركة اللي اترجعت';
  end if;
end
$rb$;
