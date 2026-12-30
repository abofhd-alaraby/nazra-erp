-- =====================================================================
-- 20261230120000_h03d_review_fixes_rollback.sql
--
-- رجوع H03d بس: بيشيل اللي H03d ضافه بالظبط، وبيرجّع تعريفات الدوال
-- والسياسات والصلاحيات اللي كانت قبلها حرفيًا (مأخوذة من البناء السابق).
--
-- ما بيمسش دليل H03: أعمدة platform_audit_logs.tenant_id/session_id،
-- وجدول platform_tenant_sessions، وtenants.archived_at، وكل صفوف التدقيق.
-- بقاء الصفوف مش معناه بقاء دليلها — فالرجوع ده مش بيمسح دليل.
-- =====================================================================

begin;

do $guard$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'platform_set_admin') then
    raise exception 'ROLLBACK_BLOCKED: H03d مش مركّبة — مفيش حاجة تترجع.';
  end if;
end $guard$;

-- 1) كائنات H03d (التريجرات قبل الدوال)
drop trigger if exists trg_platform_session_end on auth.sessions;
drop trigger if exists trg_platform_audit_bind on public.platform_audit_logs;
drop trigger if exists trg_platform_audit_no_update on public.platform_audit_logs;
drop trigger if exists trg_platform_audit_no_delete on public.platform_audit_logs;
drop trigger if exists trg_platform_audit_no_truncate on public.platform_audit_logs;
drop trigger if exists trg_platform_admin_eligibility on public.platform_admins;

drop function if exists public.platform_on_auth_session_end();
drop function if exists public.platform_audit_bind();
drop function if exists public.platform_audit_append_only();
drop function if exists public.platform_admin_eligibility_changed();
drop function if exists public.platform_set_admin(uuid, text, boolean);
drop function if exists public.platform_audit_write(text, uuid, text, text, jsonb);
drop function if exists public.platform_live_session();
drop function if exists public.platform_auth_session_live(uuid, uuid);

drop policy if exists "Platform owners can view audit logs" on public.platform_audit_logs;

-- 2) التعريفات السابقة حرفيًا (من البناء قبل H03d)
CREATE OR REPLACE FUNCTION public.platform_acting_tenant()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _t uuid;
begin
  if auth.uid() is null or not public.is_platform_owner(auth.uid()) then
    return null;
  end if;
  select s.tenant_id into _t
    from public.platform_tenant_sessions s
    join public.tenants t on t.id = s.tenant_id
   where s.admin_id = auth.uid()
     and s.expires_at > now()
     and t.archived_at is null            -- شركة مؤرشفة = الجلسة مقفولة فورًا
     and s.auth_session_id is not null
     and s.auth_session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
   limit 1;
  return _t;
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_acting_session()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _t uuid;
  _exp timestamptz;
  _name text;
begin
  if auth.uid() is null or not public.is_platform_owner(auth.uid()) then
    return null;
  end if;

  select s.tenant_id, s.expires_at into _t, _exp
    from public.platform_tenant_sessions s
    join public.tenants t on t.id = s.tenant_id
   where s.admin_id = auth.uid()
     and s.expires_at > now()
     and t.archived_at is null
     and s.auth_session_id is not null
     and s.auth_session_id = nullif(auth.jwt() ->> 'session_id', '')::uuid
   limit 1;

  if _t is null then
    return null;
  end if;

  select t.name into _name from public.tenants t where t.id = _t;
  return jsonb_build_object('tenant_id', _t, 'company', _name, 'expires_at', _exp);
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_enter_tenant(_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _exp timestamptz := now() + interval '60 minutes';
  _name text;
  _archived timestamptz;
  _sid uuid := gen_random_uuid();
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name, t.archived_at into _name, _archived from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;
  if _archived is not null then
    raise exception 'TENANT_ARCHIVED: الشركة مؤرشفة. رجّعها الأول من صفحة الشركات.' using errcode = '22023';
  end if;

  insert into public.platform_tenant_sessions
    (admin_id, tenant_id, session_id, auth_session_id, entered_at, expires_at)
  values (auth.uid(), _tenant_id, _sid,
          nullif(auth.jwt() ->> 'session_id', '')::uuid, now(), _exp)
  on conflict (admin_id) do update
    set tenant_id = excluded.tenant_id,
        session_id = excluded.session_id,
        auth_session_id = excluded.auth_session_id,
        entered_at = excluded.entered_at,
        expires_at = excluded.expires_at;

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id, _sid, 'enter_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name, 'expires_at', _exp));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name,
                            'session_id', _sid, 'expires_at', _exp,
                            'bound_to_login', (auth.jwt() ->> 'session_id') is not null);
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_leave_tenant()
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _t uuid;
  _sid uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select s.tenant_id, s.session_id into _t, _sid
    from public.platform_tenant_sessions s where s.admin_id = auth.uid();
  delete from public.platform_tenant_sessions where admin_id = auth.uid();

  if _t is not null then
    insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
    values (auth.uid(), _t, _sid, 'leave_tenant', 'tenant', _t::text, '{}'::jsonb);
  end if;

  return _t is not null;
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_restore_tenant(_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _name text;
  _sid  uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  -- الإرجاع بيفك الأرشفة بس: مفيش فتح جلسة، ومفيش إرجاع صلاحيات ضاعت.
  update public.tenants
     set archived_at = null, updated_at = now()
   where id = _tenant_id and archived_at is not null
   returning name into _name;

  if _name is null then
    raise exception 'TENANT_NOT_ARCHIVED' using errcode = '22023';
  end if;

  select s.session_id into _sid
    from public.platform_tenant_sessions s where s.admin_id = auth.uid();

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id, _sid, 'restore_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name));

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'archived', false);
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_update_tenant(_tenant_id uuid, _name text DEFAULT NULL::text, _slug text DEFAULT NULL::text, _trial_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _before jsonb;
  _after  jsonb;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select to_jsonb(t) into _before from public.tenants t where t.id = _tenant_id;
  if _before is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  if _name is not null and length(btrim(_name)) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;
  -- نفس عقد السلَج بالظبط زي platform_provision_tenant_for_owner:
  -- نفس القواعد، نفس رسالة الرفض، ونفس قفل التزامن.
  if _slug is not null and btrim(_slug) <> '' then
    if btrim(_slug) !~ '^[a-z0-9-]{3,40}$' then
      raise exception 'INVALID_SLUG: حروف لاتينية صغيرة وأرقام وشرطات، من 3 لـ 40' using errcode = '22023';
    end if;
    perform pg_advisory_xact_lock(hashtext('provision_slug:' || lower(btrim(_slug))));
    if exists (select 1 from public.tenants t
                where lower(t.slug) = lower(btrim(_slug)) and t.id <> _tenant_id) then
      raise exception 'SLUG_TAKEN: الاسم المختصر % مستخدم بالفعل لشركة تانية', btrim(_slug)
        using errcode = '23505';
    end if;
  end if;
  if _trial_days is not null and (_trial_days < 0 or _trial_days > 90) then
    raise exception 'INVALID_TRIAL_DAYS' using errcode = '22023';
  end if;

  update public.tenants
     set name = coalesce(nullif(btrim(_name), ''), name),
         slug = coalesce(nullif(btrim(_slug), ''), slug),
         trial_ends_at = case when _trial_days is null then trial_ends_at
                              else now() + make_interval(days => _trial_days) end,
         updated_at = now()
   where id = _tenant_id;

  select to_jsonb(t) into _after from public.tenants t where t.id = _tenant_id;

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id,
          (select s.session_id from public.platform_tenant_sessions s where s.admin_id = auth.uid()),
          'update_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('before', _before, 'after', _after));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_archive_tenant(_tenant_id uuid, _confirm_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _name   text;
  _counts jsonb;
  _biz    bigint;
  _str    bigint;
  _sid    uuid;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  select t.name into _name from public.tenants t where t.id = _tenant_id;
  if _name is null then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  if btrim(coalesce(_confirm_name, '')) <> btrim(_name) then
    raise exception 'NAME_MISMATCH: المتوقع "%" — اللي وصل "%"',
      _name, coalesce(_confirm_name, '<فاضي>')
      using errcode = '22023';
  end if;

  _counts := public.platform_tenant_row_counts(_tenant_id);
  _biz := coalesce((_counts->>'business_rows')::bigint, 0);
  _str := coalesce((_counts->>'structure_rows')::bigint, 0);

  select s.session_id into _sid
    from public.platform_tenant_sessions s
   where s.admin_id = auth.uid() and s.tenant_id = _tenant_id;

  -- السجل قبل التنفيذ
  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id, _sid, 'archive_tenant', 'tenant', _tenant_id::text,
          jsonb_build_object('company', _name,
                             'business_rows', _biz, 'structure_rows', _str,
                             'business', _counts->'business', 'structure', _counts->'structure'));

  update public.tenants
     set archived_at = coalesce(archived_at, now()), updated_at = now()
   where id = _tenant_id;

  -- الأرشفة بتقفل أي جلسة مفتوحة على الشركة دي — أي مالك منصة، مش اللي أرشف بس.
  delete from public.platform_tenant_sessions where tenant_id = _tenant_id;

  return jsonb_build_object('tenant_id', _tenant_id, 'company', _name, 'mode', 'archived',
                            'business_rows', _biz, 'structure_rows', _str,
                            'business', _counts->'business', 'structure', _counts->'structure');
end
$function$;

CREATE OR REPLACE FUNCTION public.platform_set_subscription(_tenant_id uuid, _status text, _paid_until timestamp with time zone DEFAULT NULL::timestamp with time zone, _note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _before text;
  _after  text;
begin
  if not public.is_platform_owner(auth.uid()) then
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;
  if _status not in ('trial', 'active', 'comp', 'read_only', 'suspended') then
    raise exception 'INVALID_STATUS: %', _status using errcode = '22023';
  end if;
  if not exists (select 1 from public.tenants t where t.id = _tenant_id) then
    raise exception 'TENANT_NOT_FOUND' using errcode = '22023';
  end if;

  _before := public.tenant_subscription_state(_tenant_id);

  update public.tenants
     set subscription_status = _status,
         paid_until = case when _status = 'active' then coalesce(_paid_until, paid_until) else paid_until end,
         is_active  = case when _status = 'suspended' then false else true end,
         suspended_at = case when _status = 'suspended' then now() else null end,
         updated_at = now()
   where id = _tenant_id;

  _after := public.tenant_subscription_state(_tenant_id);

  insert into public.platform_audit_logs (admin_id, tenant_id, session_id, action, target_type, target_id, details)
  values (auth.uid(), _tenant_id,
          (select s.session_id from public.platform_tenant_sessions s where s.admin_id = auth.uid()),
          'set_subscription', 'tenant', _tenant_id::text,
          jsonb_build_object('status', _status, 'paid_until', _paid_until,
                             'before', _before, 'after', _after, 'note', _note));

  return jsonb_build_object('tenant_id', _tenant_id, 'before', _before, 'after', _after);
end
$function$;

CREATE OR REPLACE FUNCTION public.is_tenant_member(_user_id uuid, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM public.user_tenants
        WHERE user_id = _user_id AND tenant_id = _tenant_id
    )
$function$;

CREATE OR REPLACE FUNCTION public.tenant_is_writable(_tenant_id uuid DEFAULT get_current_tenant())
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- 'grace' مكتوبة عن قصد: العميل المتأخر يوم واحد مش بيتقطع، والـ٧ أيام
  -- اللي الحزمة بتوعد بيها بتبقى حقيقية. بعدها read_only زي ما هو.
  select coalesce(public.tenant_subscription_state(_tenant_id) in ('trial', 'active', 'grace'), false);
$function$;

CREATE OR REPLACE FUNCTION public.guard_tenant_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _tenant uuid;
  _state  text;
begin
  -- service_role / postgres / مهمة صيانة: مفيش مستخدم في الجلسة، مفيش حارس.
  if auth.uid() is null then
    return null;
  end if;
  -- مالك المنصة مش عضو في أي شركة؛ كتابته بتمر من دوال المنصة.
  if public.is_platform_admin(auth.uid()) then
    return null;
  end if;

  _tenant := public.get_current_tenant();
  if _tenant is null then
    return null; -- مسار تسجيل/تجهيز: الشركة لسه مش موجودة، provision_tenant بيتحقق بنفسه
  end if;

  _state := public.tenant_subscription_state(_tenant);
  -- القائمة في مكان واحد: tenant_is_writable. أي حالة تتضاف ليها بتتضاف هنا
  -- تلقائيًا — النسخة القديمة كان فيها قائمة تانية جوه الحارس، فحالة «سماح»
  -- اتضافت في الدالة وفاضلة مرفوضة في التريجر.
  if public.tenant_is_writable(_tenant) then
    return null;
  end if;

  raise exception 'TENANT_READ_ONLY: الشركة في وضع «%» — % على % مرفوض. البيانات محفوظة، ومفيش مسح.',
    _state, TG_OP, TG_TABLE_NAME
    using errcode = '42501',
          hint = 'القراءة شغالة. الكتابة بترجع بعد تجديد الاشتراك.';
end
$function$;

CREATE OR REPLACE FUNCTION public.check_financial_limit(_user_id uuid, _tenant uuid, _limit_type text, _amount numeric)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _role_id uuid;
  _max_value numeric;
  _role_value numeric;
  _enforcement text;
  _override_amount numeric;
  _o_inv numeric; _o_cred numeric; _o_disc numeric; _o_susp timestamptz;
  _norm text;
  _is_service boolean;
begin
  -- H03: مالك منصة داخل جلسة على الشركة دي — مش خاضع لحدود الشركة.
  -- الأهلية من platform_acting_tenant (is_platform_owner صريح + جلسة سارية + شركة غير مؤرشفة).
  if auth.uid() is not null and _user_id = auth.uid()
     and public.platform_acting_tenant() = _tenant then
    return true;
  end if;

  -- استثناء الخدمة الموجود في التعريف الأصلي: بيتخطى فحص الهوية عشان
  -- المهام الداخلية (triggers/backfill) تشتغل من غير JWT. مش ترخيص لحد —
  -- مفيش user_id بيتمرر، ومسار الخدمة مش بيفتح أي صلاحية بحد ذاته.
  _is_service := public.ulim_is_service_call();
  if _is_service then
    null;
  elsif auth.uid() is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;

  -- عقد المدخلات: المُدخل الغايب رفض معروف (false) — مش خطأ ومش null.
  -- قبل كده كان بيرجع null، وnull في شرط IF NOT معناها «عدّي».
  if _user_id is null or _tenant is null or _amount is null then
    return false;
  end if;

  -- التقييم للمستدعي نفسه بس. مفيش استثناء أدمن هنا: كل مستدعيات الريبو
  -- بتبعت auth.uid() (20260203052132 و20260426025758)، فأي user_id تاني
  -- غلط برمجي مش حالة مسموحة.
  if auth.uid() is not null and _user_id is distinct from auth.uid() then
    raise exception 'PERMISSION_DENIED: التقييم للمستدعي نفسه بس' using errcode = '42501';
  end if;
  -- مسار الخدمة بيتخطى ربط الشركة كمان: مفيش JWT يعني get_current_tenant()
  -- بترجّع null، وربط شركة حقيقية بـnull كان هيرفض كل نداء خدمة.
  if not _is_service and _tenant is distinct from public.get_current_tenant() then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;

  -- تطبيع اسم النوع: نفس الأسماء اللي المستدعين بيبعتوها، وبمسافات وحالة
  -- حروف مش مؤثرة. النوع اللي مش في القايمة خطأ صريح، مش موافقة صامتة.
  _norm := case lower(btrim(coalesce(_limit_type, '')))
    when 'invoice'        then 'invoice'
    when 'invoice_amount' then 'invoice'
    when 'credit'         then 'credit'
    when 'credit_limit'   then 'credit'
    when 'discount'       then 'discount'
    else null
  end;
  if _norm is null then
    raise exception 'UNKNOWN_LIMIT_TYPE: %', coalesce(_limit_type, '<null>') using errcode = '22023';
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into _o_inv, _o_cred, _o_disc, _o_susp
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = _tenant
  limit 1;

  if _o_susp is not null then
    return _amount <= 0;
  end if;

  -- قاعدة اختيار حتمية: أحدث صف، والفاصل النهائي هو الدور نفسه (جزء من
  -- المفتاح) — مفيش صفين بنفس الترتيب يخلّوا النتيجة عشوائية.
  select custom_role_id into _role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = _tenant
  order by created_at desc nulls last, role
  limit 1;

  if _role_id is not null then
    select
      case _norm
        when 'discount' then max_discount_percentage
        when 'credit'   then max_credit_limit
        when 'invoice'  then max_invoice_amount
        else null
      end,
      coalesce(limit_enforcement ->> _norm, 'db')
    into _role_value, _enforcement
    from public.role_limits
    where role_id = _role_id and tenant_id = _tenant
    -- حتمي: أحدث صف بـupdated_at (وبعده created_at)، والفاصل النهائي id.
    order by coalesce(to_jsonb(role_limits) ->> 'updated_at',
                      to_jsonb(role_limits) ->> 'created_at') desc nulls last,
             coalesce(to_jsonb(role_limits) ->> 'id', '')
    limit 1;
  end if;

  -- المفتاح: الدور اللي تنفيذه مقفول بيعدّي من غير سقف
  if _enforcement = 'off' then
    return true;
  end if;

  _override_amount := case _norm
    when 'invoice'  then _o_inv
    when 'credit'   then _o_cred
    when 'discount' then _o_disc
    else null
  end;
  _max_value := public.ulim_effective(_override_amount, _role_value);
  if _max_value is null then
    return true;
  end if;
  return _amount <= _max_value;
end;
$function$;

-- 3) السياسات السابقة
drop policy if exists "Super admins can manage" on public.platform_admins;
create policy "Super admins can manage"
  on public.platform_admins
  for all
  to authenticated
  using ((public.get_platform_role(auth.uid()) = 'super_admin'::text))
  with check ((public.get_platform_role(auth.uid()) = 'super_admin'::text));

drop policy if exists "Platform admins can view audit logs" on public.platform_audit_logs;
create policy "Platform admins can view audit logs"
  on public.platform_audit_logs
  for select
  to authenticated
  using (public.is_platform_admin(auth.uid()));

-- 4) الصلاحيات السابقة على platform_admins
grant insert, update, delete on public.platform_admins to authenticated;

commit;
