-- H01-أ — إصلاح مقاس: مسار التسجيل كان بيقع بعد ما الأسندة اتقفلت على نفس الشركة.
--
-- القياس: POST /auth/v1/admin/users رجّع 500 "Database error creating new user"،
-- والسبب من السجل: assign_new_user_role line 21 → CUSTOM_ROLE_MISSING «مدير النظام».
--
-- ليه: handle_new_user (المؤجَّل للنص ب) بيعمل INSERT عريان في public.tenants،
-- والأدوار النظامية الستة بتتزرع بس جوه private.provision_tenant_core — يعني
-- الشركة اللي بتتولد من التسجيل بتتولد بلا أدوار. قبل النص أ الأسندة كانت
-- بتلاقي «مدير النظام» عند شركة تانية (الفهرس القديم بالاسم بس)، وده بالظبط
-- العطل اللي H01 بيقفله: مستخدم في شركة بيدخل بصفة دور شركة تانية.
--
-- الإصلاح: كل شركة جديدة تتزرع لها الأدوار النظامية لحظة الإنشاء، من تريجر على
-- tenants — بنفس الأسماء والـbase_role اللي provision_tenant_core بيزرعها، ومن
-- غير أي لمس لـhandle_new_user ولا لـassign_new_user_role.
-- كل الشركات الموجودة عندها الأدوار دي بالفعل أو بتتزرع بالـbackfill تحت.

create or replace function private.seed_tenant_system_roles(p_tenant_id uuid)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  -- نفس الستة اللي provision_tenant_core بيزرعهم، بنفس الترتيب والاسم.
  _sys text[][] := array[
    ['admin',      'مدير النظام'],
    ['accountant', 'محاسب'],
    ['sales',      'موظف مبيعات'],
    ['warehouse',  'أمين مخزن'],
    ['hr',         'موارد بشرية'],
    ['sales',      'مشاهد']
  ];
  _i integer;
  _n integer := 0;
begin
  if p_tenant_id is null then
    return 0;
  end if;

  for _i in 1 .. array_length(_sys, 1) loop
    if not exists (select 1 from public.custom_roles cr
                    where cr.tenant_id = p_tenant_id and cr.name = _sys[_i][2]) then
      insert into public.custom_roles (name, tenant_id, is_system, is_active, base_role)
      values (_sys[_i][2], p_tenant_id, true, true, _sys[_i][1]::public.app_role);
      _n := _n + 1;
    end if;
  end loop;

  -- «مشاهد»: نفس سبعة أقسام القراءة اللي provision_tenant_core بيزرعها (هـ-٢).
  insert into public.role_section_permissions
    (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
  select cr.id, v.section, p_tenant_id, true, false, false, false
    from public.custom_roles cr
    cross join (values ('dashboard'), ('customers'), ('quotations'), ('sales_orders'),
                       ('invoices'), ('products'), ('inventory')) as v(section)
   where cr.tenant_id = p_tenant_id and cr.name = 'مشاهد' and cr.base_role = 'sales'
     and not exists (select 1 from public.role_section_permissions rsp
                      where rsp.role_id = cr.id and rsp.section = v.section);

  return _n;
end;
$$;

create or replace function private.tenants_seed_system_roles()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform private.seed_tenant_system_roles(new.id);
  return new;
end;
$$;

drop trigger if exists trg_tenants_seed_system_roles on public.tenants;
create trigger trg_tenants_seed_system_roles
  after insert on public.tenants
  for each row execute function private.tenants_seed_system_roles();

-- backfill: الشركات اللي اتولدت من مسار التسجيل القديم وماعندهاش أدوار نظامية.
-- بيزرع بس — مابيحذفش ومابيعدّلش أي صف موجود.
do $$
declare
  _t record;
  _total integer := 0;
begin
  for _t in select t.id, t.name from public.tenants t
             where not exists (select 1 from public.custom_roles cr
                                where cr.tenant_id = t.id and cr.name = 'مدير النظام')
  loop
    _total := _total + private.seed_tenant_system_roles(_t.id);
  end loop;
  raise notice 'H01A-FIX: seeded % system roles for tenants that had none', _total;
end;
$$;
