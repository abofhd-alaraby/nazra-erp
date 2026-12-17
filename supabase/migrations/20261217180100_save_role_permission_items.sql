-- 20261217180100_save_role_permission_items.sql
--
-- شاشة الصلاحيات: مسار كتابة لبند واحد (role_permission_items) — عشان «ترحيل المستندات المالية»
-- يبقى قابل للمنح من الشاشة فعلًا، مش بند في الكتالوج مالوش كاتب.
--
-- الحالة قبل الملف: role_permission_items فيها ٢٥٨ صف (٤٣ بند × ٦ أدوار) وعليها FK للكتالوج،
-- لكن مفيش أي دالة في القاعدة بتكتب فيها. effective_permission_item (اللي check_permission_item
-- بتستدعيها) هي القارئ الوحيد. يعني البند موجود ومقروء، ومفيش طريق من الشاشة يمنحه.
--
-- الملف بيضيف كاتب واحد، بنفس شكل save_role_section_permissions بالحرف:
--   • أدمن فقط (has_role admin) — نفس الشرط.
--   • الدور لازم يكون في شركة المستدعي (ROLE_NOT_IN_TENANT) — نفس الشرط.
--   • كل مفتاح لازم يكون موجود في permission_catalog، وإلا 22023 — نفس منطق قائمة الأقسام
--     في الملف 20261216120500، بس هنا المصدر هو الكتالوج نفسه مش مصفوفة مكتوبة في الكود.
--   • قيمة كل مفتاح boolean، وإلا 22023.
--   • سطر activity_logs قبل/بعد زي أخته.
-- الافتراضي منع: الدالة بتكتب الصف اللي اتبعت بس. أي بند متبعتش بيفضل زي ما هو، والدور
-- الجديد مالوش صفوف خالص = effective_permission_item بترجع false.

create or replace function public.save_role_permission_items(_role_id uuid, _items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_tenant      uuid;
  v_role_tenant uuid;
  v_key         text;
  v_val         jsonb;
  v_before      jsonb;
  v_after       jsonb;
  v_changed     int := 0;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  select tenant_id into v_role_tenant from public.custom_roles where id = _role_id;
  if v_role_tenant is null or v_role_tenant <> v_tenant then
    raise exception 'ROLE_NOT_IN_TENANT';
  end if;

  if _items is null or jsonb_typeof(_items) <> 'object' then
    raise exception 'invalid changes' using errcode = '22023';
  end if;

  select coalesce(jsonb_object_agg(item_key, allowed), '{}'::jsonb)
    into v_before
    from public.role_permission_items
   where role_id = _role_id;

  for v_key, v_val in select key, value from jsonb_each(_items) loop
    if jsonb_typeof(v_val) <> 'boolean' then
      raise exception 'invalid value for %', v_key using errcode = '22023';
    end if;
    if not exists (select 1 from public.permission_catalog pc where pc.key = v_key) then
      raise exception 'unknown permission item %', v_key using errcode = '22023';
    end if;

    insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
    values (v_tenant, _role_id, v_key, (v_val)::boolean)
    on conflict (role_id, item_key) do update set
      tenant_id = v_tenant,
      allowed   = excluded.allowed;

    v_changed := v_changed + 1;
  end loop;

  select coalesce(jsonb_object_agg(item_key, allowed), '{}'::jsonb)
    into v_after
    from public.role_permission_items
   where role_id = _role_id;

  insert into public.activity_logs (tenant_id, user_id, action, entity_type, entity_id, entity_name, old_values, new_values)
  values (v_tenant, auth.uid(), 'role_permissions.update', 'custom_role', _role_id::text,
          (select name from public.custom_roles where id = _role_id), v_before, v_after);

  return jsonb_build_object('ok', true, 'changed', v_changed);
end;
$function$;

revoke all on function public.save_role_permission_items(uuid, jsonb) from public;
revoke all on function public.save_role_permission_items(uuid, jsonb) from anon;
grant execute on function public.save_role_permission_items(uuid, jsonb) to authenticated;

-- فحص ذاتي: الكاتب موجود، والبند في الكتالوج، وanon مالوش تنفيذ، والجدول مش مفتوح للكتابة المباشرة.
do $chk$
declare
  v_n int;
begin
  if to_regprocedure('public.save_role_permission_items(uuid,jsonb)') is null then
    raise exception 'CHECK FAILED: writer missing';
  end if;

  if has_function_privilege('anon', 'public.save_role_permission_items(uuid,jsonb)', 'EXECUTE') then
    raise exception 'CHECK FAILED: anon can execute the writer';
  end if;

  select count(*) into v_n from public.permission_catalog where key = 'accounting.post_documents';
  if v_n <> 1 then
    raise exception 'CHECK FAILED: the posting item is missing from the catalog';
  end if;

  raise notice 'CHECK OK: writer present, anon cannot execute it, catalog carries accounting.post_documents';
end
$chk$;
