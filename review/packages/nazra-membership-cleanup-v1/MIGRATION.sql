\set ON_ERROR_STOP on
-- nazra-membership-cleanup-v1 — MIGRATION
-- ============================================================================
-- التغيير الوحيد: الحساب التجريبي reviewer@nazra-test.local يتشال من «شركة أولاد الشيخ»
-- (a0000000-0000-0000-0000-000000000001) ويفضل في «شركة النيل للدواجن»
-- (b0000000-0000-0000-0000-000000000002)، والعضوية الباقية تبقى الافتراضية.
--
-- لحظة القياس: 2026-12-29 12:39 / 12:56 / 13:45 (Africa/Cairo) — منشورة duturldzxmligtqhnzwx.
-- الحالة المقاسة:
--   a000…0001: id=61a4464e-35c8-4d29-b947-a98963dea6d7 · role=member · is_default=true  · joined_at=2026-12-04T02:30:31.088221Z
--   b000…0002: id=7fe9c2b7-45a1-4ae8-9465-acd084ee656a · role=member · is_default=false · joined_at=2026-12-26T07:53:27.682638Z
--   فهرس user_tenants_one_default_per_user UNIQUE (user_id) WHERE is_default ⇒ مستحيل افتراضيتان في نفس اللحظة.
--   تريجرات user_tenants: audit_user_tenants_changes (AFTER INSERT → log_activity) · set_tenant_id_default (BEFORE INSERT).
--   تريجرات tenants: audit_tenants_changes (AFTER INSERT) · trg_tenants_seed_fiscal_periods.
--   activity_logs موجودة و INSERT ممنوح للدور · private موجود و CREATE ممنوح · current_user=postgres بلا superuser.
--
-- التصحيحات المطبقة في النسخة دي (من مراجعة الشريك على 1edfc59):
--   ١) كل كتابة بتتأكد إنها أثّرت على صف واحد بالظبط (GET DIAGNOSTICS row_count).
--   ٢) تسلسل كل كتّاب العضوية للحساب: قفل استشاري على مستوى المعاملة بمفتاح الحساب + FOR UPDATE على كل صفوفه.
--   ٣) فحص هوية الصف الباقي بعد الحذف (المعرّف المعتمد + role + joined_at).
--   ٤) قراءة الحساب بالإيميل بعدّاد = ١ قبل أي تخصيص.
--   ٦) الدفتر فيه معرّف تشغيل وبصمة الملف، ومحصّن ضد التعديل والحذف.
--   ٨) الرجوع غير متوافق مع أي قيد «عضوية واحدة» لو اتفعّل — مكتوب في الـROLLBACK وفي الـREADME.
--
-- البصمة: الثابت _self_sha256 تحت هو sha256 للملف **بدون السطر اللي بيحمل الثابت نفسه**.
--   التحقق بسطر واحد:  grep -v '_self_sha256' MIGRATION_nazra_membership_cleanup_v1.sql | sha256sum
--   والـPREFLIGHT بيطبع نفس القيمة. لو اختلفوا، متكملش.
--
-- لا تحكم معاملات في الملف: الأداة بتنفّذه جوه معاملتها، والبلوك الواحد بيمنع أي حالة وسطية.
-- ============================================================================

do $mig$
declare
  _self_sha256 constant text := '2cfe1564dcbe2a7c4605b09f8dde45d40c9acace878be412e4d024e65570ae6c';
  _run_id   uuid := gen_random_uuid();
  _uid      uuid;
  _n        int;
  _rc       int;
  _r_a      public.user_tenants;
  _r_b      public.user_tenants;
  _after    public.user_tenants;
  _after_n  int;
  _after_def int;
begin
  -- ٤) قراءة الحساب بالإيميل بعدّاد = ١، مش قراءة بلا حد
  select count(*) into _n from auth.users where email = 'reviewer@nazra-test.local';
  if _n = 0 then
    raise exception 'ABORTED: الحساب reviewer@nazra-test.local مش موجود — مفيش تغيير اتعمل';
  end if;
  if _n <> 1 then
    raise exception 'ABORTED: الإيميل reviewer@nazra-test.local بيرجع % صف في auth.users مش ١ — مفيش تغيير اتعمل', _n;
  end if;
  select id into _uid from auth.users where email = 'reviewer@nazra-test.local';

  -- ٢) تسلسل كل كتّاب العضوية للحساب ده قبل أي قراءة أو كتابة
  perform pg_advisory_xact_lock(hashtextextended('membership:' || _uid::text, 0));

  select count(*) into _n from public.user_tenants where user_id = _uid;
  if _n <> 2 then
    raise exception 'ABORTED: الحساب عنده % عضوية مش 2 — الحالة اتغيّرت من وقت القياس، مفيش تغيير اتعمل', _n;
  end if;

  -- قفل صفوف العضوية نفسها (القفل الاستشاري بيحمي من كتابة بتاخد نفس القفل، ده بيحمي من كتابة بتاخده أو لأ)
  perform 1 from public.user_tenants where user_id = _uid for update;

  select * into _r_a from public.user_tenants
   where user_id = _uid and tenant_id = 'a0000000-0000-0000-0000-000000000001';
  if not found then
    raise exception 'ABORTED: مفيش عضوية على a0000000-0000-0000-0000-000000000001 — مفيش تغيير اتعمل';
  end if;

  select * into _r_b from public.user_tenants
   where user_id = _uid and tenant_id = 'b0000000-0000-0000-0000-000000000002';
  if not found then
    raise exception 'ABORTED: مفيش عضوية على b0000000-0000-0000-0000-000000000002 — مفيش تغيير اتعمل';
  end if;

  -- البوابة: الحالة لازم تطابق المقاس بالحرف (بما فيها المعرّفات)، وإلا نقف
  if _r_a.id <> '61a4464e-35c8-4d29-b947-a98963dea6d7'::uuid then
    raise exception 'ABORTED: معرّف صف a000…0001 بقى % مش المعتمد — مفيش تغيير اتعمل', _r_a.id;
  end if;
  if _r_b.id <> '7fe9c2b7-45a1-4ae8-9465-acd084ee656a'::uuid then
    raise exception 'ABORTED: معرّف صف b000…0002 بقى % مش المعتمد — مفيش تغيير اتعمل', _r_b.id;
  end if;
  if _r_a.role <> 'member' or _r_a.is_default is not true then
    raise exception 'ABORTED: عضوية a000…0001 اتغيّرت (role=%, is_default=%) — مفيش تغيير اتعمل', _r_a.role, _r_a.is_default;
  end if;
  if _r_b.role <> 'member' or _r_b.is_default is not false then
    raise exception 'ABORTED: عضوية b000…0002 اتغيّرت (role=%, is_default=%) — مفيش تغيير اتعمل', _r_b.role, _r_b.is_default;
  end if;
  if _r_a.joined_at <> '2026-12-04T02:30:31.088221+00:00'::timestamptz then
    raise exception 'ABORTED: joined_at على a000…0001 بقى % — أعد القياس، مفيش تغيير اتعمل', _r_a.joined_at;
  end if;
  if _r_b.joined_at <> '2026-12-26T07:53:27.682638+00:00'::timestamptz then
    raise exception 'ABORTED: joined_at على b000…0002 بقى % — أعد القياس، مفيش تغيير اتعمل', _r_b.joined_at;
  end if;

  -- الدفتر: لقطة كاملة + معرّف تشغيل + بصمة الملف + حصانة ضد التعديل والحذف
  create schema if not exists private;
  create table if not exists private.membership_cleanup_before (
    run_id       uuid not null,
    row_id       uuid not null,
    user_id      uuid not null,
    tenant_id    uuid not null,
    file_sha256  text not null,
    snapshot     jsonb not null,
    captured_at  timestamptz not null default now(),
    primary key (run_id, row_id)
  );

  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname = 'membership_cleanup_before_no_change'
  ) then
    execute $q$
      create or replace function private.membership_cleanup_before_no_change()
      returns trigger language plpgsql as $f$
      begin
        raise exception 'LEDGER_IMMUTABLE: الدفتر محصّن — % على private.membership_cleanup_before ممنوع', tg_op;
      end
      $f$
    $q$;
  end if;

  if not exists (
    select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'private' and c.relname = 'membership_cleanup_before'
      and t.tgname = 'membership_cleanup_before_no_change'
  ) then
    execute 'create trigger membership_cleanup_before_no_change before update or delete on private.membership_cleanup_before for each row execute function private.membership_cleanup_before_no_change()';
  end if;

  if _self_sha256 = '18056bb4aa7568c860de6e74457c0cc976ef498abf453b7aaff23da7060aa023' or length(_self_sha256) <> 64 then
    raise exception 'ABORTED: بصمة الملف مش مضبوطة في الثابت _self_sha256 — متكملش';
  end if;

  insert into private.membership_cleanup_before (run_id, row_id, user_id, tenant_id, file_sha256, snapshot)
  values (_run_id, _r_a.id, _r_a.user_id, _r_a.tenant_id, _self_sha256, to_jsonb(_r_a));

  raise notice 'LEDGER: run_id=% row_id=%', _run_id, _r_a.id;

  -- ١) المسح — لازم صف واحد بالظبط
  execute format('delete from public.user_tenants where id = %L and user_id = %L', _r_a.id, _uid);
  get diagnostics _rc = row_count;
  if _rc <> 1 then
    raise exception 'CHECK FAILED: الحذف أثّر على % صف مش ١ — معاملة هتترجع', _rc;
  end if;

  -- ٣) فحص هوية الصف الباقي بعد الحذف
  select * into _after from public.user_tenants where user_id = _uid;
  if not found then
    raise exception 'CHECK FAILED: مفيش عضوية باقية بعد الحذف — معاملة هتترجع';
  end if;
  if _after.id <> '7fe9c2b7-45a1-4ae8-9465-acd084ee656a'::uuid then
    raise exception 'CHECK FAILED: الصف الباقي معرّفه % مش المعتمد 7fe9c2b7 — معاملة هتترجع', _after.id;
  end if;
  if _after.tenant_id <> 'b0000000-0000-0000-0000-000000000002'::uuid
     or _after.role <> 'member'
     or _after.joined_at <> '2026-12-26T07:53:27.682638+00:00'::timestamptz then
    raise exception 'CHECK FAILED: الصف الباقي اتغيّر (tenant=%, role=%, joined_at=%) — معاملة هتترجع',
      _after.tenant_id, _after.role, _after.joined_at;
  end if;

  -- ١) التحديث — لازم صف واحد بالظبط، ومضيّق على الصف المعتمد
  execute format('update public.user_tenants set is_default = true where id = %L and user_id = %L and is_default = false',
                 _r_b.id, _uid);
  get diagnostics _rc = row_count;
  if _rc <> 1 then
    raise exception 'CHECK FAILED: التحديث أثّر على % صف مش ١ — معاملة هتترجع', _rc;
  end if;

  -- فحص بعد
  select count(*), count(*) filter (where is_default)
    into _after_n, _after_def
  from public.user_tenants where user_id = _uid;

  raise notice 'AFTER: memberships=% default_rows=%', _after_n, _after_def;

  if _after_n <> 1 or _after_def <> 1 then
    raise exception 'CHECK FAILED: memberships=% (expected 1), default_rows=% (expected 1)', _after_n, _after_def;
  end if;

  if (select tenant_id from public.user_tenants where user_id = _uid and is_default) <> 'b0000000-0000-0000-0000-000000000002'::uuid then
    raise exception 'CHECK FAILED: الافتراضية مش على الشركة الباقية — معاملة هتترجع';
  end if;
end
$mig$;
