-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: e2784a4b165b3d6547a6fa69a19353e1270b41a64e0a883f8a39fa1156a9c1b9

-- ============================================================================
-- H18 — حراس سجلات التدقيق وحراس المصاريف: ١٨ دالة و١٠ تريجرات في الريبو
--
-- الجرد (٢٨ ديسمبر): في الكتالوج الحيّ ٢٤ دالة و١٢ تريجر مفيش أي ترحيل بيعملهم.
-- الستة دالات والتريجرين بتوع مسار الدفع اتغطّوا في H10 وH17. الباقي هنا.
--
-- الأخطر في اللي جاي: **مفيش أي تريجر على `activity_logs` ولا `audit_trail` في الريبو أصلاً.**
-- مش ناقصين — مش موجودين خالص. يعني قاعدة مبنية من الريبو، سجل التدقيق فيها قابل للتعديل
-- والحذف والتفريغ من غير أي محاولة حماية، والحقول الحساسة بتتخزن زي ما هي.
--
-- المصدر: لقطة الكتالوج الحيّ 20261218000000_baseline_from_live.sql.
--
-- **الفروق عن الحيّ — اثنان، ومحدّدان:**
--   ١) search_path: كل الـ١٨ بقى فيه 'pg_temp' في الآخر. الحيّ فيه ٥ على 'pg_catalog' و١١ على
--      'pg_catalog', 'public' و٢ على 'public'. بلا pg_temp، المخطط المؤقت بيتفحص الأول، فأي
--      مستخدم داخل يقدر يغطي اسم بجدول مؤقت. التغيير في proconfig بس، الجسم ما اتلمسش.
--   ٢) **كل** قراءات كتالوج بوستجرس في الـ١٨ اتحوّلت لمؤهَّلة (pg_catalog.pg_proc · pg_class ·
--      pg_trigger · pg_get_userbyid · current_setting · to_regprocedure). مش الحارسين بس:
--      activity_logs_retention_allowed وrun_activity_logs_retention وbackfill_activity_logs_redaction
--      وaudit_trail_append_only كانوا بيقروا pg_class/pg_trigger بلا تأهيل. الجسمين المعدّلين
--      بوستجرس إلى pg_catalog.pg_proc / pg_catalog.pg_class / pg_catalog.pg_get_userbyid /
--      pg_catalog.current_setting / pg_catalog.to_regprocedure. الحارس بيعدّ صفوف في pg_proc
--      عشان يقرر لو المسح مشروع؛ pg_temp.pg_proc بصفّين بيرجّع count = 2، يعني الحارس بيسمح
--      بالمسح للي عمله. **بصمتين الدولتين دول اتعاد حسابهم على الجسم المعدّل، فمش هيطابقوا الحيّ
--      بالقصد** — والحي فيه نفس الثغرة، فالإصلاح هنا هو اللي يتنقل للحنّي بعد كده.
-- باقي الـ١٦ جسم منقولين حرفيًا وبصماتهم زي الحيّ.
--
-- بصمات الأجسام — محسوبة على prosrc كما يُخزَّن بالحرف (شاملة سطر البدء وسطر الانتهاء):
--   activity_logs_identifying_keys         sha256 d046caa39d2597a49c5cc9279410797bb7dd7cba89cc9ee7e94d978865b55306
--                                          md5    a1fdafa24a7b51076651951b4d191bb3
--   activity_logs_secret_keys              sha256 b879cf27397c94be7572471c2e1088698039095bc2ae3062d3e4fed4fb06c589
--                                          md5    13a0aba94e0631eeffeb5fe2fbf02648
--   activity_logs_sensitive_keys           sha256 89e55d6b9fabf5747a159a1404e038cc6c5bc73ca4940a5113d01f7b3450ba6e
--                                          md5    ca20f1d758e0ad4b8bdd2491a04c0634
--   audit_masked_keys                      sha256 656c7290453980259be4563b7ebfdb86e49292190c3694ba574b49fa12cf1760
--                                          md5    8e9d5d990ba0814de4020f72f8ca1e53
--   audit_sensitive_keys                   sha256 72d716aa9c1c1303f6518e159807879cd63c4a5581bf97f357e9fcfe6eab89af
--                                          md5    2fc33bca396ae81bf90ce826453083c3
--   activity_logs_redact_row               sha256 be551be4b9b7abe48d9bf4a5581b6be29f49637562003d4e6f8218976ceb4fee
--                                          md5    86614624c6e9e54f090fb12e63b4d58d
--   audit_redact_row                       sha256 ba0b19c6ef934eb7942ea7a6b4e85f3138217824a5f928cfb5c1879c7f14a787
--                                          md5    3c2645674c41eff2c29faccc914c4491
--   activity_logs_redact                   sha256 6d3bf68914cd75dc48ea389ee8440c5ee54793be1cf0879142751e0625104e40
--                                          md5    8969e63d8e89de39cd1071634239857d
--   audit_trail_redact                     sha256 232400ce98a697a5839ccd561218c53b457a7d3b8c6d259bde996d09ae1c5275
--                                          md5    749b2d60e261237b461bd89e6a89625d
--   activity_logs_retention_allowed        sha256 70917958fbed7a82356beb4bd514e7632615b2573329169980b89abd81852f2e
--                                          md5    c5c4096c7b5197cf246e8b02973ab39e
--   purge_old_activity_logs                sha256 9e2cf82cce9acba4d3ab65e39d60b64721db08aa1a5e59313956f9c4d8fa0c2f
--                                          md5    3e28cca6fc60f8cc39fe731f8f25d8e3
--   purge_orphan_activity_logs             sha256 110d7a6b47445dba076e1ecb6c94d725b25adf172deeba38aabe380946505836
--                                          md5    1d2a8b1746317cc6a79ecd8150800f3a
--   run_activity_logs_retention            sha256 a66fd5b678c978fd80a4231b7a0519ee0c376e94edf0fe0ab19702ec5400905f
--                                          md5    457e849c8dac66aabe2e5c8fd4fbbc9b
--   backfill_activity_logs_redaction       sha256 97441e21e3b863c62dfee0102a0174d2545c316b823dd09e011aeb0dd0912f7b
--                                          md5    f798cb24b7ee7d054ec1beb23b624472
--   activity_logs_append_only              sha256 289e9f18ac51e02999575a1a97e6bb6ffe21c09af4d270f02266315df878938b
--                                          md5    1175d74df03a35ad4ca0572ac06f54c9
--   audit_trail_append_only                sha256 9e250375ba21bfff3d1bde9bb4a3a7a68ec7a1d6c680444c84536f035ccbb705
--                                          md5    fa53a37383593a4f798b3076568fc46b
--   block_client_expense_status_change     sha256 952f614bfa03cc9c355057d43a581091f1199d52e017ef2f4c79dd6443b1b2a7
--                                          md5    a25bda0816585e9bc7fcd1a8fb3a4f0a
--   force_client_expense_pending           sha256 6779a234adce4f222a432fedfb49c50731b5a6dde537170afe2ae633bcf75de2
--                                          md5    24087d26d446828fe5e9fce9384d8fa5
-- التحقق بيقارن md5 لأنه مدمج في بوستجرس ومش محتاج pgcrypto (مكانها غير مضمون).
--
-- الترتيب: مفاتيح الحقول أولًا، بعدها التعمية، بعدها الحارس والصيانة، بعدها حارسا المصاريف،
-- بعدها التريجرات. plpgsql بيحلّ الأسماء وقت التشغيل، فالترتيب للقراءة مش للصحة.
--
-- prosecdef: الحي فيه **7 definer** و**11 invoker**، والتحقق بيقارن كل دالة بالمتوقع
-- بتاعها من الكتالوج، مش شرط مجمّع. الشرط المجمّع بيفشل حزمة صح.
--
-- حد التسليم بالنص: **الأجسام منقولة من السيرفر ومتحققة بالبصمة. بلوك التحقق والتراجع
-- مكتوبين ومش متشغّلين. الحزمة بلا قياس، ومحتاجة هارنس.**
-- لا يغيّر رقم مالي ولا يحذف صفوفًا. على المنشورة: كل دي موجودة بالفعل، فالترحيل لا يغيّر شيئًا.
-- ============================================================================

DO $$ BEGIN
  RAISE NOTICE 'H18 execute | db=% | user=%', current_database(), current_user;
END $$;

-- ---------------------------------------------------------------------------
-- 1) دوال سجلات التدقيق — مفاتيح الحقول أولًا، بعدها التعمية، بعدها الحارس والصيانة
-- ---------------------------------------------------------------------------
-- public.activity_logs_identifying_keys()
CREATE OR REPLACE FUNCTION public.activity_logs_identifying_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;
revoke all on function public.activity_logs_identifying_keys() from public, anon, authenticated, service_role;
-- public.activity_logs_secret_keys()
CREATE OR REPLACE FUNCTION public.activity_logs_secret_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  select array['password','password_hash','encrypted_password','password_salt','salt',
                'secret_key','secret_encrypted','api_key','access_token','refresh_token',
                'two_factor_secret','totp_secret','mfa_secret','otp_secret','backup_codes','recovery_codes',
                'confirmation_token','token_hash','link_token_hash','refresh_token_hmac_key',
                'client_secret','client_secret_hash','hmac_key','jwt_secret','service_role_key','anon_key',
                'session_token','private_key']::text[];
$function$;
revoke all on function public.activity_logs_secret_keys() from public, anon, authenticated, service_role;
-- public.activity_logs_sensitive_keys()
CREATE OR REPLACE FUNCTION public.activity_logs_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;
revoke all on function public.activity_logs_sensitive_keys() from public, anon, authenticated, service_role;
-- public.audit_masked_keys()
CREATE OR REPLACE FUNCTION public.audit_masked_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;
revoke all on function public.audit_masked_keys() from public, anon, authenticated, service_role;
-- public.audit_sensitive_keys()
CREATE OR REPLACE FUNCTION public.audit_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
  -- every key this package redacts: the five masked keys plus the credentials dropped to null
  select public.audit_masked_keys() || array[
    'secret_key','secret_encrypted','backup_codes','recovery_codes',
    'totp_secret','mfa_secret','otp_secret','two_factor_secret',
    'password','password_hash','encrypted_password','password_salt','salt',
    'api_key','anon_key','service_role_key','jwt_secret','hmac_key',
    'access_token','refresh_token','session_token','confirmation_token','token_hash',
    'link_token_hash','refresh_token_hmac_key','client_secret','client_secret_hash',
    'private_key']::text[];
$function$;
revoke all on function public.audit_sensitive_keys() from public, anon, authenticated, service_role;
-- public.activity_logs_redact_row(p_row jsonb)
CREATE OR REPLACE FUNCTION public.activity_logs_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.activity_logs_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.activity_logs_identifying_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  foreach v_key in array public.activity_logs_secret_keys() loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;
revoke all on function public.activity_logs_redact_row(p_row jsonb) from public, anon, authenticated, service_role;
-- public.audit_redact_row(p_row jsonb)
CREATE OR REPLACE FUNCTION public.audit_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.audit_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.audit_masked_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  -- everything the map redacts that is not one of the five masked keys: credentials, dropped whole
  foreach v_key in array array(select k
                                 from unnest(public.audit_sensitive_keys()) as k
                                where k <> all (public.audit_masked_keys())) loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;
revoke all on function public.audit_redact_row(p_row jsonb) from public, anon, authenticated, service_role;
-- public.activity_logs_redact()
CREATE OR REPLACE FUNCTION public.activity_logs_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
begin
  new.old_values := public.activity_logs_redact_row(new.old_values);
  new.new_values := public.activity_logs_redact_row(new.new_values);
  return new;
end;
$function$;
revoke all on function public.activity_logs_redact() from public, anon, authenticated, service_role;
-- public.audit_trail_redact()
CREATE OR REPLACE FUNCTION public.audit_trail_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
begin
  new.before_value := public.audit_redact_row(new.before_value);
  new.after_value  := public.audit_redact_row(new.after_value);
  return new;
end;
$function$;
revoke all on function public.audit_trail_redact() from public, anon, authenticated, service_role;
-- public.activity_logs_retention_allowed()
CREATE OR REPLACE FUNCTION public.activity_logs_retention_allowed()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_owner text;
  v_role oid;
begin
  select pg_catalog.pg_get_userbyid(c.relowner) into v_owner
    from pg_catalog.pg_class c where c.oid = 'public.activity_logs'::regclass;
  -- The owner path is decided before the shared role is looked at, on purpose: if the role is
  -- missing, the owner must still be able to run retention, and the answer must not depend on the
  -- order of the conditions below.
  if session_user = v_owner then
    return true;
  end if;
  -- A missing role is a refusal, not an error: pg_has_role() would raise 42704 and turn a
  -- "you may not purge" into a crash. to_regrole() answers NULL instead.
  v_role := to_regrole('nazra_retention');
  if v_role is null then
    return false;
  end if;
  return pg_has_role(session_user, v_role, 'MEMBER');
end;
$function$;
revoke all on function public.activity_logs_retention_allowed() from public, anon, authenticated, service_role;
-- public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer)
CREATE OR REPLACE FUNCTION public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_tenant is null then
    raise exception 'TENANT_REQUIRED: purge_old_activity_logs needs an explicit tenant' using errcode = '22023';
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- The flag is transaction-local, but a raise inside the loop would leave it 'on' for the rest of
  -- the transaction, and anything else running there could then delete log rows. So it is cleared on
  -- the way out of a failure too, before the error is passed on.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id = p_tenant
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;
revoke all on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) from public, anon, authenticated, service_role;
grant execute on function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer, p_batch integer) to nazra_retention;
-- public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer)
CREATE OR REPLACE FUNCTION public.purge_orphan_activity_logs(p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- Same guard on the flag as purge_old_activity_logs: cleared on the failure path too.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id is null
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;
revoke all on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) from public, anon, authenticated, service_role;
grant execute on function public.purge_orphan_activity_logs(p_retention_days integer, p_batch integer) to nazra_retention;
-- public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer)
CREATE OR REPLACE FUNCTION public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_tenant_deleted integer;
  v_orphan_deleted integer;
  v_disabled text;
  v_present integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;

  v_tenant_deleted := public.purge_old_activity_logs(p_tenant, p_retention_days, p_batch);
  v_orphan_deleted := public.purge_orphan_activity_logs(p_retention_days, p_batch);

  select count(*),
         string_agg(t.tgname, ', ') filter (where t.tgenabled <> 'O')
    into v_present, v_disabled
    from pg_catalog.pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
     and not t.tgisinternal;

  if v_present <> 3 then
    raise exception 'GUARD_MISSING: % of 3 guard triggers present after the purge', v_present using errcode = 'ZA003';
  end if;
  if v_disabled is not null then
    raise exception 'GUARD_DISABLED: % not enabled after the purge', v_disabled using errcode = 'ZA003';
  end if;

  return jsonb_build_object('tenant_rows_deleted', v_tenant_deleted,
                            'orphan_rows_deleted', v_orphan_deleted,
                            'guard', 'enabled');
end;
$function$;
revoke all on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) from public, anon, authenticated, service_role;
grant execute on function public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer, p_batch integer) to nazra_retention;
-- public.backfill_activity_logs_redaction()
CREATE OR REPLACE FUNCTION public.backfill_activity_logs_redaction()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
declare
  v_n integer;
  v_guarded boolean;
begin
  if session_user <> (select pg_catalog.pg_get_userbyid(c.relowner)
                        from pg_catalog.pg_class c where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: the redaction backfill runs only as the table owner (session_user = %)', session_user
      using errcode = 'ZA002';
  end if;

  v_guarded := exists (select 1 from pg_catalog.pg_trigger
                        where tgrelid = 'public.activity_logs'::regclass
                          and tgname = 'activity_logs_no_update' and not tgisinternal);
  if v_guarded then
    execute 'alter table public.activity_logs disable trigger activity_logs_no_update';
  end if;

  -- Same key list as the trigger, and the same function to decide whether a row would change.
  update public.activity_logs a
     set old_values = public.activity_logs_redact_row(a.old_values),
         new_values = public.activity_logs_redact_row(a.new_values)
   where (a.old_values ?| public.activity_logs_sensitive_keys()
       or a.new_values ?| public.activity_logs_sensitive_keys())
     and (public.activity_logs_redact_row(a.old_values) is distinct from a.old_values
       or public.activity_logs_redact_row(a.new_values) is distinct from a.new_values);
  get diagnostics v_n = row_count;

  if v_guarded then
    execute 'alter table public.activity_logs enable trigger activity_logs_no_update';
  end if;

  return v_n;
end
$function$;
revoke all on function public.backfill_activity_logs_redaction() from public, anon, authenticated, service_role;
-- public.activity_logs_append_only()
CREATE OR REPLACE FUNCTION public.activity_logs_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
begin
  if tg_op = 'DELETE'
     and pg_catalog.current_setting('nazra.activity_retention', true) = 'on'
     and public.activity_logs_retention_allowed()
     and (select count(*)
            from pg_catalog.pg_proc p
            join pg_catalog.pg_class c on c.oid = 'public.activity_logs'::regclass
           where p.oid = any (array[pg_catalog.to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)'),
                                    pg_catalog.to_regprocedure('public.purge_orphan_activity_logs(integer,integer)')])
             and pg_catalog.pg_get_userbyid(p.proowner) = pg_catalog.pg_get_userbyid(c.relowner)) = 2
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = 'ZA001',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.run_activity_logs_retention(tenant, days).';
end;
$function$;
revoke all on function public.activity_logs_append_only() from public, anon, authenticated, service_role;
-- public.audit_trail_append_only()
CREATE OR REPLACE FUNCTION public.audit_trail_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
begin
  -- This function is NOT SECURITY DEFINER, so current_user here is the role that is really
  -- running the statement. current_user alone is NOT enough, and that was a measured hole: the
  -- dedicated path is a SECURITY DEFINER caller, so by the time its DELETE reaches this trigger the
  -- effective user is the owner, and SET ROLE moves current_user too. The identity test therefore
  -- has to be on session_user, which SET ROLE cannot change and which stays the role that actually
  -- connected, even through a SECURITY DEFINER call.
  --
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its own
  -- transaction and runs as the table owner. Two things must both hold, and each is checked rather
  -- than assumed: session_user is the table owner or a member of the dedicated retention role
  -- (nazra_retention: no login, no privileges on this table, EXECUTE on that one function), and the
  -- retention function is owned by the same owner as the table (so the definer call cannot be
  -- repointed at another owner's function). A client can set the flag, but its session_user is
  -- neither, so the gate stays shut. TRUNCATE never takes this branch.
  --
  -- SCOPE OF THIS GUARANTEE, stated plainly: the guard stops NON-OWNER roles. It does not stop the
  -- owner role, and it cannot: the owner can drop the trigger. That is why the retention runs under
  -- a role that is not the owner, and why the ownership question is recorded as a follow-up.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and (session_user = (select pg_catalog.pg_get_userbyid(c.relowner)
                            from pg_catalog.pg_class c
                           where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent, pg_has_role() with a NULL
          -- oid is NULL, so the gate refuses with its own exception instead of raising "role does
          -- not exist". A missing role must read as a refusal, not as a broken guard.
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     and exists (select 1
                   from pg_catalog.pg_proc p
                   join pg_catalog.pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_catalog.pg_get_userbyid(p.proowner) = pg_catalog.pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  -- P0001, not 42501: a caller must be able to tell the append-only refusal apart from a plain
  -- privilege refusal, which is what PostgreSQL raises with 42501. The two are different events.
  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = 'P0001',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(). A hard DELETE of a company is refused here '
                 'on purpose; archiving a company is a separate package.';
end;
$function$;
revoke all on function public.audit_trail_append_only() from public, anon, authenticated, service_role;
-- ---------------------------------------------------------------------------
-- 2) حارسا المصاريف — منع العميل من تغيير الحالة، وإرجاع الاعتماد لمعلّق عند التعديل
-- ---------------------------------------------------------------------------
-- public.block_client_expense_status_change()
CREATE OR REPLACE FUNCTION public.block_client_expense_status_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'EXPENSE_STATUS_CLIENT_FORBIDDEN: تغيير حالة المصروف من العميل ممنوع — استخدم approve-expense'
      USING ERRCODE = '42501';
  END IF;
  IF current_user IN ('authenticated', 'anon')
     AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by
          OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason) THEN
    RAISE EXCEPTION 'EXPENSE_APPROVAL_FIELDS_FORBIDDEN: حقول الاعتماد بتتكتب من الاعتماد فقط'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;
revoke all on function public.block_client_expense_status_change() from public, anon, authenticated, service_role;
-- public.force_client_expense_pending()
CREATE OR REPLACE FUNCTION public.force_client_expense_pending()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  -- الدوال SECURITY DEFINER بتشتغل بـpostgres، فالشرط ده مش بيلمسها
  IF current_user IN ('authenticated', 'anon') THEN
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.rejection_reason := NULL;
  END IF;
  RETURN NEW;
END;
$function$;
revoke all on function public.force_client_expense_pending() from public, anon, authenticated, service_role;
-- ---------------------------------------------------------------------------
-- 3) التريجرات العشرة
-- ---------------------------------------------------------------------------
drop trigger if exists activity_logs_no_update on public.activity_logs;
CREATE TRIGGER activity_logs_no_update BEFORE UPDATE ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION public.activity_logs_append_only();
drop trigger if exists activity_logs_no_delete on public.activity_logs;
CREATE TRIGGER activity_logs_no_delete BEFORE DELETE ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION public.activity_logs_append_only();
drop trigger if exists activity_logs_no_truncate on public.activity_logs;
CREATE TRIGGER activity_logs_no_truncate BEFORE TRUNCATE ON public.activity_logs FOR EACH STATEMENT EXECUTE FUNCTION public.activity_logs_append_only();
drop trigger if exists activity_logs_redact on public.activity_logs;
CREATE TRIGGER activity_logs_redact BEFORE INSERT ON public.activity_logs FOR EACH ROW EXECUTE FUNCTION public.activity_logs_redact();
drop trigger if exists audit_trail_no_update on public.audit_trail;
CREATE TRIGGER audit_trail_no_update BEFORE UPDATE ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION public.audit_trail_append_only();
drop trigger if exists audit_trail_no_delete on public.audit_trail;
CREATE TRIGGER audit_trail_no_delete BEFORE DELETE ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION public.audit_trail_append_only();
drop trigger if exists audit_trail_no_truncate on public.audit_trail;
CREATE TRIGGER audit_trail_no_truncate BEFORE TRUNCATE ON public.audit_trail FOR EACH STATEMENT EXECUTE FUNCTION public.audit_trail_append_only();
drop trigger if exists audit_trail_redact on public.audit_trail;
CREATE TRIGGER audit_trail_redact BEFORE INSERT ON public.audit_trail FOR EACH ROW EXECUTE FUNCTION public.audit_trail_redact();
drop trigger if exists trg_block_client_expense_status on public.expenses;
CREATE TRIGGER trg_block_client_expense_status BEFORE UPDATE ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.block_client_expense_status_change();
drop trigger if exists trg_force_client_expense_pending on public.expenses;
CREATE TRIGGER trg_force_client_expense_pending BEFORE INSERT ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.force_client_expense_pending();

-- ---------------------------------------------------------------------------
-- 4) تحقق: ١٨ دالة موجودة بنفس التوقيع، SECURITY DEFINER، الجسم زي المسجّل، و١٠ تريجرات
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_oid oid;
  v_src text;
  v_bad text := '';
  v_sig text := '';
  v_def text := '';
BEGIN
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_identifying_keys'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_identifying_keys') THEN
      v_sig := v_sig || ' activity_logs_identifying_keys';
    ELSE
      v_bad := v_bad || ' activity_logs_identifying_keys';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_secret_keys'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_secret_keys') THEN
      v_sig := v_sig || ' activity_logs_secret_keys';
    ELSE
      v_bad := v_bad || ' activity_logs_secret_keys';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_sensitive_keys'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_sensitive_keys') THEN
      v_sig := v_sig || ' activity_logs_sensitive_keys';
    ELSE
      v_bad := v_bad || ' activity_logs_sensitive_keys';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_masked_keys'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'audit_masked_keys') THEN
      v_sig := v_sig || ' audit_masked_keys';
    ELSE
      v_bad := v_bad || ' audit_masked_keys';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_sensitive_keys'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'audit_sensitive_keys') THEN
      v_sig := v_sig || ' audit_sensitive_keys';
    ELSE
      v_bad := v_bad || ' audit_sensitive_keys';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact_row'
     AND pg_get_function_identity_arguments(p.oid) = 'p_row jsonb';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact_row') THEN
      v_sig := v_sig || ' activity_logs_redact_row';
    ELSE
      v_bad := v_bad || ' activity_logs_redact_row';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_redact_row'
     AND pg_get_function_identity_arguments(p.oid) = 'p_row jsonb';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'audit_redact_row') THEN
      v_sig := v_sig || ' audit_redact_row';
    ELSE
      v_bad := v_bad || ' audit_redact_row';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact') THEN
      v_sig := v_sig || ' activity_logs_redact';
    ELSE
      v_bad := v_bad || ' activity_logs_redact';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_trail_redact'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'audit_trail_redact') THEN
      v_sig := v_sig || ' audit_trail_redact';
    ELSE
      v_bad := v_bad || ' audit_trail_redact';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_retention_allowed'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_retention_allowed') THEN
      v_sig := v_sig || ' activity_logs_retention_allowed';
    ELSE
      v_bad := v_bad || ' activity_logs_retention_allowed';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'purge_old_activity_logs'
     AND pg_get_function_identity_arguments(p.oid) = 'p_tenant uuid, p_retention_days integer, p_batch integer';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'purge_old_activity_logs') THEN
      v_sig := v_sig || ' purge_old_activity_logs';
    ELSE
      v_bad := v_bad || ' purge_old_activity_logs';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'purge_orphan_activity_logs'
     AND pg_get_function_identity_arguments(p.oid) = 'p_retention_days integer, p_batch integer';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'purge_orphan_activity_logs') THEN
      v_sig := v_sig || ' purge_orphan_activity_logs';
    ELSE
      v_bad := v_bad || ' purge_orphan_activity_logs';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'run_activity_logs_retention'
     AND pg_get_function_identity_arguments(p.oid) = 'p_tenant uuid, p_retention_days integer, p_batch integer';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'run_activity_logs_retention') THEN
      v_sig := v_sig || ' run_activity_logs_retention';
    ELSE
      v_bad := v_bad || ' run_activity_logs_retention';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'backfill_activity_logs_redaction'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'backfill_activity_logs_redaction') THEN
      v_sig := v_sig || ' backfill_activity_logs_redaction';
    ELSE
      v_bad := v_bad || ' backfill_activity_logs_redaction';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_append_only'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'activity_logs_append_only') THEN
      v_sig := v_sig || ' activity_logs_append_only';
    ELSE
      v_bad := v_bad || ' activity_logs_append_only';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_trail_append_only'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'audit_trail_append_only') THEN
      v_sig := v_sig || ' audit_trail_append_only';
    ELSE
      v_bad := v_bad || ' audit_trail_append_only';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'block_client_expense_status_change'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'block_client_expense_status_change') THEN
      v_sig := v_sig || ' block_client_expense_status_change';
    ELSE
      v_bad := v_bad || ' block_client_expense_status_change';
    END IF;
  END IF;
  SELECT p.oid INTO v_oid FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'force_client_expense_pending'
     AND pg_get_function_identity_arguments(p.oid) = '';
  IF v_oid IS NULL THEN
    -- فرق بين «مش موجودة خالص» و«موجودة بتوقيع مختلف»: الأول تبعية مكسورة، التاني تحقق فاشل
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.proname = 'force_client_expense_pending') THEN
      v_sig := v_sig || ' force_client_expense_pending';
    ELSE
      v_bad := v_bad || ' force_client_expense_pending';
    END IF;
  END IF;

  IF v_bad <> '' THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: دوال مش موجودة خالص بعد الترحيل:%', v_bad;
  END IF;
  IF v_sig <> '' THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: دوال موجودة بتوقيع مختلف عن المتوقع:%', v_sig;
  END IF;

  -- prosecdef المتوقع لكل دالة على حدة، من الكتالوج الحيّ. الحي نفسه فيه ٧ definer و١١ invoker:
  -- الشرط المعمّم «الكل definer» بيفشل حزمة صح، وبيوجّه التشخيص لناحية غلط.
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_identifying_keys') IS DISTINCT FROM false THEN
    v_def := v_def || ' activity_logs_identifying_keys(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_secret_keys') IS DISTINCT FROM false THEN
    v_def := v_def || ' activity_logs_secret_keys(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_sensitive_keys') IS DISTINCT FROM false THEN
    v_def := v_def || ' activity_logs_sensitive_keys(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'audit_masked_keys') IS DISTINCT FROM false THEN
    v_def := v_def || ' audit_masked_keys(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'audit_sensitive_keys') IS DISTINCT FROM false THEN
    v_def := v_def || ' audit_sensitive_keys(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact_row') IS DISTINCT FROM false THEN
    v_def := v_def || ' activity_logs_redact_row(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'audit_redact_row') IS DISTINCT FROM false THEN
    v_def := v_def || ' audit_redact_row(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact') IS DISTINCT FROM true THEN
    v_def := v_def || ' activity_logs_redact(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'audit_trail_redact') IS DISTINCT FROM true THEN
    v_def := v_def || ' audit_trail_redact(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_retention_allowed') IS DISTINCT FROM false THEN
    v_def := v_def || ' activity_logs_retention_allowed(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'purge_old_activity_logs') IS DISTINCT FROM true THEN
    v_def := v_def || ' purge_old_activity_logs(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'purge_orphan_activity_logs') IS DISTINCT FROM true THEN
    v_def := v_def || ' purge_orphan_activity_logs(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'run_activity_logs_retention') IS DISTINCT FROM true THEN
    v_def := v_def || ' run_activity_logs_retention(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'backfill_activity_logs_redaction') IS DISTINCT FROM true THEN
    v_def := v_def || ' backfill_activity_logs_redaction(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'activity_logs_append_only') IS DISTINCT FROM true THEN
    v_def := v_def || ' activity_logs_append_only(definer)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'audit_trail_append_only') IS DISTINCT FROM false THEN
    v_def := v_def || ' audit_trail_append_only(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'block_client_expense_status_change') IS DISTINCT FROM false THEN
    v_def := v_def || ' block_client_expense_status_change(invoker)';
  END IF;
  IF (SELECT p.prosecdef FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'force_client_expense_pending') IS DISTINCT FROM false THEN
    v_def := v_def || ' force_client_expense_pending(invoker)';
  END IF;

  IF v_def <> '' THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: prosecdef مش زي الحيّ (المتوقع: definer/invoker لكل واحدة):%', v_def;
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_identifying_keys';
  IF md5(v_src) <> 'a1fdafa24a7b51076651951b4d191bb3' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_identifying_keys — expected % got %', 'a1fdafa24a7b51076651951b4d191bb3', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_secret_keys';
  IF md5(v_src) <> '13a0aba94e0631eeffeb5fe2fbf02648' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_secret_keys — expected % got %', '13a0aba94e0631eeffeb5fe2fbf02648', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_sensitive_keys';
  IF md5(v_src) <> 'ca20f1d758e0ad4b8bdd2491a04c0634' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_sensitive_keys — expected % got %', 'ca20f1d758e0ad4b8bdd2491a04c0634', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_masked_keys';
  IF md5(v_src) <> '8e9d5d990ba0814de4020f72f8ca1e53' THEN
    RAISE EXCEPTION 'BODY CHANGED: audit_masked_keys — expected % got %', '8e9d5d990ba0814de4020f72f8ca1e53', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_sensitive_keys';
  IF md5(v_src) <> '2fc33bca396ae81bf90ce826453083c3' THEN
    RAISE EXCEPTION 'BODY CHANGED: audit_sensitive_keys — expected % got %', '2fc33bca396ae81bf90ce826453083c3', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact_row';
  IF md5(v_src) <> '86614624c6e9e54f090fb12e63b4d58d' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_redact_row — expected % got %', '86614624c6e9e54f090fb12e63b4d58d', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_redact_row';
  IF md5(v_src) <> '3c2645674c41eff2c29faccc914c4491' THEN
    RAISE EXCEPTION 'BODY CHANGED: audit_redact_row — expected % got %', '3c2645674c41eff2c29faccc914c4491', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_redact';
  IF md5(v_src) <> '8969e63d8e89de39cd1071634239857d' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_redact — expected % got %', '8969e63d8e89de39cd1071634239857d', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_trail_redact';
  IF md5(v_src) <> '749b2d60e261237b461bd89e6a89625d' THEN
    RAISE EXCEPTION 'BODY CHANGED: audit_trail_redact — expected % got %', '749b2d60e261237b461bd89e6a89625d', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_retention_allowed';
  IF md5(v_src) <> 'c5c4096c7b5197cf246e8b02973ab39e' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_retention_allowed — expected % got %', 'c5c4096c7b5197cf246e8b02973ab39e', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'purge_old_activity_logs';
  IF md5(v_src) <> '3e28cca6fc60f8cc39fe731f8f25d8e3' THEN
    RAISE EXCEPTION 'BODY CHANGED: purge_old_activity_logs — expected % got %', '3e28cca6fc60f8cc39fe731f8f25d8e3', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'purge_orphan_activity_logs';
  IF md5(v_src) <> '1d2a8b1746317cc6a79ecd8150800f3a' THEN
    RAISE EXCEPTION 'BODY CHANGED: purge_orphan_activity_logs — expected % got %', '1d2a8b1746317cc6a79ecd8150800f3a', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'run_activity_logs_retention';
  IF md5(v_src) <> '457e849c8dac66aabe2e5c8fd4fbbc9b' THEN
    RAISE EXCEPTION 'BODY CHANGED: run_activity_logs_retention — expected % got %', '457e849c8dac66aabe2e5c8fd4fbbc9b', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'backfill_activity_logs_redaction';
  IF md5(v_src) <> 'f798cb24b7ee7d054ec1beb23b624472' THEN
    RAISE EXCEPTION 'BODY CHANGED: backfill_activity_logs_redaction — expected % got %', 'f798cb24b7ee7d054ec1beb23b624472', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'activity_logs_append_only';
  IF md5(v_src) <> '1175d74df03a35ad4ca0572ac06f54c9' THEN
    RAISE EXCEPTION 'BODY CHANGED: activity_logs_append_only — expected % got %', '1175d74df03a35ad4ca0572ac06f54c9', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'audit_trail_append_only';
  IF md5(v_src) <> 'fa53a37383593a4f798b3076568fc46b' THEN
    RAISE EXCEPTION 'BODY CHANGED: audit_trail_append_only — expected % got %', 'fa53a37383593a4f798b3076568fc46b', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'block_client_expense_status_change';
  IF md5(v_src) <> 'a25bda0816585e9bc7fcd1a8fb3a4f0a' THEN
    RAISE EXCEPTION 'BODY CHANGED: block_client_expense_status_change — expected % got %', 'a25bda0816585e9bc7fcd1a8fb3a4f0a', md5(v_src);
  END IF;
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'force_client_expense_pending';
  IF md5(v_src) <> '24087d26d446828fe5e9fce9384d8fa5' THEN
    RAISE EXCEPTION 'BODY CHANGED: force_client_expense_pending — expected % got %', '24087d26d446828fe5e9fce9384d8fa5', md5(v_src);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'activity_logs_no_update' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر activity_logs_no_update مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'activity_logs_no_delete' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر activity_logs_no_delete مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'activity_logs_no_truncate' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر activity_logs_no_truncate مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'activity_logs_redact' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر activity_logs_redact مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'audit_trail_no_update' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر audit_trail_no_update مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'audit_trail_no_delete' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر audit_trail_no_delete مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'audit_trail_no_truncate' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر audit_trail_no_truncate مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'audit_trail_redact' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر audit_trail_redact مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_block_client_expense_status' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر trg_block_client_expense_status مش موجود';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_force_client_expense_pending' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'H18 VERIFY FAILED: التريجر trg_force_client_expense_pending مش موجود';
  END IF;

  RAISE NOTICE 'H18 VERIFY | 18 دالة + 10 تريجرات | bodies match the header fingerprint (md5)';
END $$;
