-- 20261229162000_activity_audit_family_from_live
--
-- عيلة activity_logs / audit_trail: ١٣ دالة موجودة على الشغّالة ومش في أي ملف.
-- منظومة واحدة بتتنادى من بعضها (redact → masked/secret/identifying keys،
-- append_only → retention_allowed)، فبتتنقل كمجموعة واحدة.
--
-- منقولة من الكتالوج الحيّ بالحرف (pg_get_functiondef). صفر تغيير في السلوك:
-- الدوال اللي فيها حذف (run_activity_logs_retention, purge_old_activity_logs,
-- purge_orphan_activity_logs) لسه بتاخد نفس المسار المحكوم بـ
-- current_setting('nazra.activity_retention') وnazra_retention role.

CREATE OR REPLACE FUNCTION public.activity_logs_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if tg_op = 'DELETE'
     and current_setting('nazra.activity_retention', true) = 'on'
     and public.activity_logs_retention_allowed()
     and (select count(*)
          from pg_proc p
          join pg_class c on c.oid = 'public.activity_logs'::regclass
          where p.oid = any (array[to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)'),
                                   to_regprocedure('public.purge_orphan_activity_logs(integer,integer)')])
            and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) = 2
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = 'ZA001',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.run_activity_logs_retention(tenant, days).';
end;
$function$;

CREATE OR REPLACE FUNCTION public.activity_logs_identifying_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

CREATE OR REPLACE FUNCTION public.activity_logs_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  new.old_values := public.activity_logs_redact_row(new.old_values);
  new.new_values := public.activity_logs_redact_row(new.new_values);
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.activity_logs_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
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

CREATE OR REPLACE FUNCTION public.activity_logs_retention_allowed()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_owner text;
  v_role oid;
begin
  select pg_get_userbyid(c.relowner) into v_owner
  from pg_class c where c.oid = 'public.activity_logs'::regclass;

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

CREATE OR REPLACE FUNCTION public.activity_logs_secret_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['password','password_hash','encrypted_password','password_salt','salt',
                'secret_key','secret_encrypted','api_key','access_token','refresh_token',
                'two_factor_secret','totp_secret','mfa_secret','otp_secret','backup_codes','recovery_codes',
                'confirmation_token','token_hash','link_token_hash','refresh_token_hmac_key',
                'client_secret','client_secret_hash','hmac_key','jwt_secret','service_role_key','anon_key',
                'session_token','private_key']::text[];
$function$;

CREATE OR REPLACE FUNCTION public.activity_logs_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;

CREATE OR REPLACE FUNCTION public.audit_masked_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

CREATE OR REPLACE FUNCTION public.audit_platform_admins_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_explicit text := nullif(current_setting('app.actor', true), '');
  v_claims_role text := nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role';
  v_target uuid;
  v_source text;
  v_action text;
begin
  if v_actor is not null and not exists (select 1 from auth.users where id = v_actor) then
    v_actor := null;
  end if;

  v_target := case when TG_OP = 'DELETE' then OLD.user_id else NEW.user_id end;
  v_action := case TG_OP
    when 'INSERT' then 'platform_admin_created'
    when 'UPDATE' then 'platform_admin_updated'
    else 'platform_admin_deleted'
  end;
  v_source := case
    when v_explicit is not null then 'explicit_marker'
    when v_actor is not null then 'app_user'
    else 'direct_sql'
  end;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details, ip_address)
  values (
    v_actor,
    v_action,
    'platform_admin',
    v_target::text,
    jsonb_build_object(
      'actor_source', v_source,
      'actor_uid', v_actor,
      'actor_marker', v_explicit,
      'actor_jwt_role', v_claims_role,
      'actor_session_user', session_user,
      'actor_current_user', current_user,
      'client_addr', inet_client_addr()::text,
      'application_name', current_setting('application_name', true),
      'operation', TG_OP,
      'old', case when TG_OP <> 'INSERT' then jsonb_build_object(
        'user_id', OLD.user_id, 'role', OLD.role, 'is_active', OLD.is_active,
        'created_by', OLD.created_by, 'created_at', OLD.created_at) end,
      'new', case when TG_OP <> 'DELETE' then jsonb_build_object(
        'user_id', NEW.user_id, 'role', NEW.role, 'is_active', NEW.is_active,
        'created_by', NEW.created_by, 'created_at', NEW.created_at) end
    ),
    inet_client_addr()::text
  );

  return case when TG_OP = 'DELETE' then OLD else NEW end;
end $function$;

CREATE OR REPLACE FUNCTION public.audit_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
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

CREATE OR REPLACE FUNCTION public.audit_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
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

CREATE OR REPLACE FUNCTION public.audit_trail_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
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
     and (session_user = (select pg_get_userbyid(c.relowner)
                          from pg_class c
                          where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent, pg_has_role() with a NULL
          -- oid is NULL, so the gate refuses with its own exception instead of raising "role does
          -- not exist". A missing role must read as a refusal, not as a broken guard.
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     and exists (select 1
                 from pg_proc p
                 join pg_class c on c.oid = 'public.audit_trail'::regclass
                 where p.oid = 'public.purge_old_audit_records()'::regprocedure
                   and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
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

CREATE OR REPLACE FUNCTION public.audit_trail_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  new.before_value := public.audit_redact_row(new.before_value);
  new.after_value := public.audit_redact_row(new.after_value);
  return new;
end;
$function$;
