-- 20270102142000_repo_sync_user_limits_functions.rollback.sql
-- تراجع: بيرجع النسختين القديمتين اللي كان عليها المستودع (نص 20261209130000، مقصوص على نهاية الدالة).

-- back to 20261209130000_repo_sync_02_functions_missing_13.sql :: get_user_limits
CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  if v_actor is not null and _user_id is distinct from v_actor
     and not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and (v_tenant is null or tenant_id = v_tenant)
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into v_o_inv, v_o_cred, v_o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  limit 1;
  v_has := found;

  v_eff_inv  := coalesce(v_o_inv,  v_role_inv);
  v_eff_cred := coalesce(v_o_cred, v_role_cred);
  v_eff_disc := coalesce(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,  'blocked', coalesce(v_eff_inv,  -1) = 0),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred, 'blocked', coalesce(v_eff_cred, -1) = 0),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc, 'blocked', coalesce(v_eff_disc, -1) = 0)
  );
end;
$function$;

-- back to 20261209130000_repo_sync_02_functions_missing_13.sql :: save_user_limits
CREATE OR REPLACE FUNCTION public.save_user_limits(_user_id uuid, _limits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_old public.user_limit_overrides%rowtype;
  v_new public.user_limit_overrides%rowtype;
  v_existed boolean := false;
  v_after_inv numeric;
  v_after_cred numeric;
  v_after_disc numeric;
  v_key text;
  v_val jsonb;
begin
  if v_actor is null or not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if _user_id is null then
    raise exception 'USER_REQUIRED' using errcode = '22023';
  end if;
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if _limits is null or jsonb_typeof(_limits) <> 'object' then
    raise exception 'INVALID_LIMITS' using errcode = '22023';
  end if;

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;

  foreach v_key in array array['invoice','credit','discount'] loop
    if _limits ? v_key then
      v_val := _limits -> v_key;
      if v_val is not null and jsonb_typeof(v_val) = 'null' then v_val := null; end if;
      if v_val is not null then
        if jsonb_typeof(v_val) <> 'number' then
          raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
        end if;
        if (v_val::text)::numeric < 0 then
          raise exception 'NEGATIVE_LIMIT' using errcode = '22023';
        end if;
        if v_key = 'discount' and (v_val::text)::numeric > 100 then
          raise exception 'DISCOUNT_ABOVE_100' using errcode = '22023';
        end if;
      end if;
      if v_key = 'invoice'  then v_after_inv  := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'credit'   then v_after_cred := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'discount' then v_after_disc := case when v_val is null then null else (v_val::text)::numeric end; end if;
    end if;
  end loop;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    if v_existed then
      delete from public.user_limit_overrides where id = v_old.id;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_old.id, 'DELETE', to_jsonb(v_old), null, '{}');
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor)
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

-- الصلاحيات: المستودع كان بلا منح صريح على الدالتين، يعني EXECUTE للـPUBLIC بالافتراضي.
grant execute on function public.get_user_limits(uuid) to public;
grant execute on function public.save_user_limits(uuid, jsonb) to public;
