-- 20261229150000_seed_tenant_chart_function.sql
-- ============================================================================
-- سبب الملف: زرع دليل الحسابات وخريطة الترحيل والفترة المحاسبية كان جوّه
-- `private.provision_tenant_core` بس. وأي أداة تجهيز تانية (الـseed، اختبارات
-- التثبيت، نسخة مسترجعة) إما بتكرر الأرقام في مكان تاني — وده اللي عمل تعارضات
-- قبل كده — أو بتحتاج جلسة مصادقة، و`auth.uid()` بيرجّع NULL على أي نسخة مسترجعة.
--
-- الحل: التنفيذ الوحيد بقى في دالتين بتاخدوا المستأجر كبارامتر، بلا auth.uid()
-- وبلا جلسة:
--   private.seed_tenant_chart(p_tenant_id uuid)          → jsonb {accounts, posting_keys}
--   private.seed_tenant_fiscal_periods(p_tenant_id uuid) → int (عدد الفترات المفتوحة)
-- `provision_tenant_core` بيناديهم، والـseed بينادي `seed_tenant_chart` مباشرة.
--
-- المقاس: قبل الفصل، تجهيز مستأجر كان بيدّي ٣٦ حساب · ١٤ مفتاح · ٣ فترات
-- (2026 · 2027 · 2028). الفحص في آخر الملف بيعيد نفس الأرقام من غير جلسة،
-- وبعدين `provision_tenant_core` بيتعاد كتابته بينادي الدالتين — ومقارنة
-- الحخراج قبل/بعد لازم تكون متطابقة.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create or replace function private.seed_tenant_chart(p_tenant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  _n   int := 0;
  _acc int := 0;
begin
  if p_tenant_id is null then
    raise exception 'SEED_CHART_NO_TENANT' using errcode = '22023';
  end if;

  -- (و) دليل الحسابات: نفس الـ٢٧ حساب القياسي اللي بيزرعه 20260203063444،
  --     بس بـ tenant_id الشركة. (الحسابات المزروعة القديمة بـNULL مش بتتلمس.)
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance, description)
  values
    (p_tenant_id, '1000', 'الأصول', 'Assets', 'asset', 'debit', 'إجمالي الأصول'),
    (p_tenant_id, '1100', 'الأصول المتداولة', 'Current Assets', 'asset', 'debit', 'الأصول المتداولة'),
    (p_tenant_id, '1110', 'النقدية', 'Cash', 'asset', 'debit', 'النقدية في الصندوق'),
    (p_tenant_id, '1120', 'البنوك', 'Banks', 'asset', 'debit', 'الأرصدة البنكية'),
    (p_tenant_id, '1130', 'ذمم العملاء', 'Accounts Receivable', 'asset', 'debit', 'المستحقات من العملاء'),
    (p_tenant_id, '1140', 'المخزون', 'Inventory', 'asset', 'debit', 'المخزون السلعي'),
    (p_tenant_id, '1150', 'مصروفات مدفوعة مقدماً', 'Prepaid Expenses', 'asset', 'debit', 'مصروفات مدفوعة مقدماً'),
    (p_tenant_id, '2000', 'الخصوم', 'Liabilities', 'liability', 'credit', 'إجمالي الخصوم'),
    (p_tenant_id, '2100', 'الخصوم المتداولة', 'Current Liabilities', 'liability', 'credit', 'الخصوم المتداولة'),
    (p_tenant_id, '2110', 'ذمم الموردين', 'Accounts Payable', 'liability', 'credit', 'المستحقات للموردين'),
    (p_tenant_id, '2120', 'ضريبة القيمة المضافة', 'VAT Payable', 'liability', 'credit', 'ضريبة القيمة المضافة المستحقة'),
    (p_tenant_id, '2130', 'مصروفات مستحقة', 'Accrued Expenses', 'liability', 'credit', 'مصروفات مستحقة الدفع'),
    (p_tenant_id, '3000', 'حقوق الملكية', 'Equity', 'equity', 'credit', 'حقوق الملكية'),
    (p_tenant_id, '3100', 'رأس المال', 'Capital', 'equity', 'credit', 'رأس المال المدفوع'),
    (p_tenant_id, '3200', 'الأرباح المحتجزة', 'Retained Earnings', 'equity', 'credit', 'الأرباح المحتجزة'),
    (p_tenant_id, '4000', 'الإيرادات', 'Revenue', 'revenue', 'credit', 'إجمالي الإيرادات'),
    (p_tenant_id, '4100', 'إيرادات المبيعات', 'Sales Revenue', 'revenue', 'credit', 'إيرادات المبيعات'),
    (p_tenant_id, '4200', 'إيرادات الخدمات', 'Service Revenue', 'revenue', 'credit', 'إيرادات الخدمات'),
    (p_tenant_id, '4900', 'إيرادات أخرى', 'Other Revenue', 'revenue', 'credit', 'إيرادات متنوعة'),
    (p_tenant_id, '5000', 'المصروفات', 'Expenses', 'expense', 'debit', 'إجمالي المصروفات'),
    (p_tenant_id, '5100', 'تكلفة المبيعات', 'Cost of Sales', 'expense', 'debit', 'تكلفة البضاعة المباعة'),
    (p_tenant_id, '5200', 'مصروفات الرواتب', 'Salary Expenses', 'expense', 'debit', 'مصروفات الرواتب والأجور'),
    (p_tenant_id, '5300', 'مصروفات الإيجار', 'Rent Expenses', 'expense', 'debit', 'مصروفات الإيجار'),
    (p_tenant_id, '5400', 'مصروفات المرافق', 'Utilities Expenses', 'expense', 'debit', 'مصروفات الكهرباء والماء'),
    (p_tenant_id, '5500', 'مصروفات النقل', 'Transportation Expenses', 'expense', 'debit', 'مصروفات النقل والشحن'),
    (p_tenant_id, '5600', 'مصروفات التسويق', 'Marketing Expenses', 'expense', 'debit', 'مصروفات الإعلان والتسويق'),
    (p_tenant_id, '5900', 'مصروفات أخرى', 'Other Expenses', 'expense', 'debit', 'مصروفات متنوعة');
  get diagnostics _n = row_count;
  _acc := _n;

  update public.chart_of_accounts c set parent_id = p.id
    from public.chart_of_accounts p
   where c.tenant_id = p_tenant_id and p.tenant_id = p_tenant_id
     and ((c.code = '1100' and p.code = '1000')
       or (c.code in ('1110','1120','1130','1140','1150') and p.code = '1100')
       or (c.code = '2100' and p.code = '2000')
       or (c.code in ('2110','2120','2130') and p.code = '2100')
       or (c.code in ('3100','3200') and p.code = '3000')
       or (c.code in ('4100','4200','4900') and p.code = '4000')
       or (c.code in ('5100','5200','5300','5400','5500','5600','5900') and p.code = '5000'));

  -- (ز) حسابات الترحيل: نفس تعريفات ensure_logistics_posting_accounts و
  --     ensure_credit_note_posting_accounts، مكتوبة هنا بشكل مباشر.
  --     ليه مش بنناديهم؟ لأنهم بيقروا auth.uid() من الجلسة (فمش قابلين للنداء من
  --     مسار بياخد الهوية كوسيط)، وبيرجّعوا {success:false} بدل ما يرفعوا استثناء —
  --     يعني فشلهم كان هيعدّي التجهيز بشركة من غير خريطة ترحيل. هنا الفشل بيرفع.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select p_tenant_id, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1.1.4', 'المخزون',                   'asset',     'debit'),
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = p_tenant_id and c.code = v.code);

  -- مرتجعات المبيعات: الحساب 4100 الموجود في الدليل القياسي هو «إيرادات المبيعات»،
  -- ودالة ensure_credit_note_posting_accounts الحالية بتستخدمه هو نفسه لـSALES_RETURNS.
  -- الحزمة بتكرر نفس السلوك بدل ما تخترع حساب عكسي جديد — ده قرار محاسبي مش قرار حزمة.
  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select p_tenant_id, m.pkey, c.id, m.descr
    from (values
      ('INVENTORY',         '1.1.4', 'المخزون'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب'),
      ('SALES_RETURNS',     '4100',  'مرتجعات المبيعات')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = p_tenant_id and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;


  -- (و-٢) الحسابات الخمسة اللي على المنشورة ومش في الزرع القديم (2026-12-29).
  --       الأكواد والأسماء والأنواع مسحوبة من الكتالوج الحيّ بالحرف.
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance)
  values
    (p_tenant_id, '1250', 'حساب تسوية استلام البضاعة (GR/IR)', null, 'asset', 'debit'),
    (p_tenant_id, '1290', 'ضريبة المدخلات', null, 'asset', 'debit'),
    (p_tenant_id, '3300', 'أرصدة افتتاحية', 'Opening balances', 'equity', 'credit'),
    (p_tenant_id, '4110', 'خصم مسموح به', 'Sales Discounts Allowed', 'revenue', 'debit'),
    (p_tenant_id, '4120', 'مرتجع مبيعات', 'Sales Returns', 'revenue', 'debit')
  on conflict do nothing;

  -- (ز-٢) خريطة الترحيل الكاملة: ١٤ مفتاح زي الحيّة بالحرف. المفاتيح الخمسة اللي
  --       الحزمة القديمة بتزرعها بتفضل زي ما هي (on conflict do nothing)، والناقص
  --       التسعة بيتضاف بأرقام حسابات المنشورة: CASH→1110 · BANK→1120 · AR→1130 ·
  --       AP→2110 · COGS→5100 · EXPENSE_DEFAULT→5900 · GR_IR→1250 · REVENUE→4100 ·
  --       SALES_DISCOUNT→4110.
  --       من غير المفاتيح دي `_payment_row_and_journal` (وبالتالي أي دفعة نقدية أو
  --       بنكية) بترمي «لم يتم العثور على الحساب: CASH/BANK/AR».
  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select p_tenant_id, m.pkey, c.id, m.descr
    from (values
      ('CASH',            '1110', 'النقدية'),
      ('BANK',            '1120', 'البنوك'),
      ('AR',              '1130', 'ذمم العملاء'),
      ('AP',              '2110', 'ذمم الموردين'),
      ('COGS',            '5100', 'تكلفة المبيعات'),
      ('EXPENSE_DEFAULT', '5900', 'مصروفات أخرى'),
      ('GR_IR',           '1250', 'حساب تسوية استلام البضاعة (GR/IR)'),
      ('REVENUE',         '4100', 'إيرادات المبيعات'),
      ('SALES_DISCOUNT',  '4110', 'خصم مسموح به')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = p_tenant_id and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  select count(*) into _n from public.chart_of_accounts where tenant_id = p_tenant_id;

  return jsonb_build_object(
    'accounts',      _n,
    'posting_keys',  (select count(*) from public.posting_account_map m where m.tenant_id = p_tenant_id)
  );
end
$function$;

create or replace function private.seed_tenant_fiscal_periods(p_tenant_id uuid)
returns int
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_yr int;
  _n   int;
begin
  if p_tenant_id is null then
    raise exception 'SEED_PERIODS_NO_TENANT' using errcode = '22023';
  end if;

  -- (ح) الفترة المحاسبية: تريجر 20261216120000 بيزرع 2027 و2028 لحظة إنشاء الشركة.
  --     اللي ناقص هو سنة التسجيل نفسها (شركة بتتسجل في ديسمبر ٢٠٢٦ محتاجة ٢٠٢٦
  --     عشان تقدر ترحّل أول قيد قبل يناير). بنفتحها لو مش مغطاة.
  v_yr := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  if not exists (
       select 1 from public.fiscal_periods fp
        where fp.tenant_id = p_tenant_id
          and fp.start_date <= make_date(v_yr, 1, 1)
          and fp.end_date   >= make_date(v_yr, 12, 31)
     ) then
    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (p_tenant_id, 'السنة المالية ' || v_yr::text, make_date(v_yr, 1, 1), make_date(v_yr, 12, 31), false);
  end if;

  select count(*) into _n from public.fiscal_periods fp where fp.tenant_id = p_tenant_id;
  return _n;
end
$function$;

revoke execute on function private.seed_tenant_chart(uuid) from public, anon, authenticated;
revoke execute on function private.seed_tenant_fiscal_periods(uuid) from public, anon, authenticated;


-- ---------------------------------------------------------------------------
-- إعادة كتابة provision_tenant_core: نفس الجسم، بس البلوكين اتحوّلوا نداءين.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.provision_tenant_core(_uid uuid, _company_name text, _owner_full_name text DEFAULT NULL::text, _slug text DEFAULT NULL::text, _trial_days integer DEFAULT 14)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth', 'pg_temp'
AS $function$
declare
  _name    text;
  _slug_in text;
  _slug_out text;
  _tid     uuid;
  _n       int;
  _yr      int;
  _acc     int := 0;
  _roles   int := 0;
  _res     jsonb;
  _state   text;
  -- نفس الستة اللي الشركة الموجودة عندها بالاسم، عشان أي كود بيدوّر على
  -- «مشاهد» أو «مدير النظام» يلاقيهم في كل شركة، ومحدش يخترع أسماء جديدة.
  _sys_roles text[][] := array[
    ['admin',      'مدير النظام'],
    ['accountant', 'محاسب'],
    ['sales',      'موظف مبيعات'],
    ['warehouse',  'أمين مخزن'],
    ['hr',         'موارد بشرية'],
    ['sales',      'مشاهد']
  ];
  _i int;
begin
  if _uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  _name := btrim(coalesce(_company_name, ''));
  if length(_name) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;

  if not exists (select 1 from auth.users u
                  where u.id = _uid and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED' using errcode = '42501';
  end if;

  if exists (select 1 from public.user_tenants ut where ut.user_id = _uid) then
    raise exception 'ALREADY_PROVISIONED: الحساب تابع لشركة بالفعل — مستخدم واحد = شركة واحدة'
      using errcode = '23505';
  end if;

  if exists (select 1 from public.platform_admins pa where pa.user_id = _uid and pa.is_active) then
    raise exception 'PLATFORM_ADMIN_IS_NOT_A_TENANT: مالك المنصة مش عضو في شركة' using errcode = '42501';
  end if;

  -- دعوة معلّقة على نفس البريد: الإنشاء بيتقفل. ده مش تحسين — ده اللي بيمنع
  -- إن الدعوة تموت. لو المستخدم عمل شركته الأولى، الفهرس الفريد وحارس العضوية
  -- بيمنعوا `redeem_invite` بعد كده، فالدعوة اللي اتعملتله بتبقى مستحيلة.
  -- (بيتنفّذ dynamic لأن `invites` جاي من H04؛ قاعدة من غير H04 مش هتقع هنا.)
  if to_regclass('public.invites') is not null then
    declare
      _has_invite boolean;
    begin
      execute $q$
        select exists (
          select 1 from public.invites i
           where i.accepted_at is null
             and i.revoked_at is null
             and i.expires_at > now()
             and lower(btrim(i.email)) = (select lower(btrim(u.email)) from auth.users u where u.id = $1)
        )$q$
        into _has_invite using _uid;

      if coalesce(_has_invite, false) then
        raise exception 'PENDING_INVITE: على بريدك دعوة معلّقة لشركة — افتح رابط الدعوة للانضمام، مش إنشاء شركة جديدة.'
          using errcode = '42501';
      end if;
    end;
  end if;

  if _trial_days is null or _trial_days < 0 or _trial_days > 90 then
    raise exception 'INVALID_TRIAL_DAYS' using errcode = '22023';
  end if;

  -- slug: من الاسم لو لاتيني، وإلا من معرّف عشوائي — الاسم العربي مش بيطلّع slug
  _slug_in := lower(regexp_replace(coalesce(nullif(btrim(_slug), ''), _name), '[^a-zA-Z0-9]+', '-', 'g'));
  _slug_in := btrim(_slug_in, '-');
  if length(_slug_in) < 3 then
    _slug_in := 'company-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  end if;
  _slug_out := _slug_in;
  while exists (select 1 from public.tenants t where t.slug = _slug_out) loop
    _slug_out := _slug_in || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 4);
  end loop;

  -- (أ) الشركة. التواريخ من أول لحظة: الشركة بتتولد وهي في التجربة، والحارس
  --     على جداول الشركة بيقرا الحالة من التواريخ دي.
  insert into public.tenants (name, slug, is_active, subscription_status, trial_ends_at)
  values (_name, _slug_out, true, 'trial', now() + make_interval(days => _trial_days))
  returning id into _tid;

  -- (ب) العضوية — الحارس بيثبّت is_default = true، والقيد بيمنع أي عضوية تانية
  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (_uid, _tid, 'owner', true);

  -- (ج) البروفايل: handle_new_user عمل الصف؛ الاسم الكامل بيتملّى هنا لو اتبعت
  if _owner_full_name is not null and btrim(_owner_full_name) <> '' then
    update public.profiles
       set full_name = btrim(_owner_full_name),
           updated_at = now()
     where id = _uid;
  end if;

  -- (د) دور المالك
  insert into public.user_roles (user_id, role, tenant_id)
  values (_uid, 'admin', _tid);

  -- (هـ) الأدوار النظامية جوه الشركة: كل شركة محاسبها لوحده. الأدوار دي هي اللي
  --     مسار الدعوة (H04) بيلاقيها بـ is_system + base_role، وبدونها مش هيقدر
  --     يدعو حد بدور غير admin.
  for _i in 1 .. array_length(_sys_roles, 1) loop
    -- الفحص بالاسم مش بالدور الأساسي: «موظف مبيعات» و«مشاهد» الاتنين base_role =
    -- sales، ولو الفحص بالدور الأساسي التاني بيتخطى.
    if not exists (select 1 from public.custom_roles cr
                    where cr.tenant_id = _tid and cr.name = _sys_roles[_i][2]) then
      insert into public.custom_roles (name, tenant_id, is_system, is_active, base_role)
      values (_sys_roles[_i][2], _tid, true, true, _sys_roles[_i][1]::public.app_role);
      _roles := _roles + 1;
    end if;
  end loop;

  -- (هـ-٢) «مشاهد» بيبدأ بنفس القراءة اللي الدور ده عنده في الشركة الموجودة
  --       (20261204083000): قراءة على سبعة أقسام بس، وبلا أي كتابة.
  insert into public.role_section_permissions
    (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
  select cr.id, v.section, _tid, true, false, false, false
    from public.custom_roles cr
    cross join (values ('dashboard'), ('customers'), ('quotations'), ('sales_orders'),
                       ('invoices'), ('products'), ('inventory')) as v(section)
   where cr.tenant_id = _tid and cr.name = 'مشاهد' and cr.base_role = 'sales'
     and not exists (select 1 from public.role_section_permissions rsp
                      where rsp.role_id = cr.id and rsp.section = v.section);

  -- (و) دليل الحسابات وخريطة الترحيل: التنفيذ الوحيد في private.seed_tenant_chart.
  --     الأرقام (٣٦ حساب · ١٤ مفتاح) مش مكررة هنا — أي تغيير بيتعمل في مكان واحد.
  _acc := (private.seed_tenant_chart(_tid) ->> 'accounts')::int;

  -- (ح) الفترة المحاسبية: التنفيذ الوحيد في private.seed_tenant_fiscal_periods.
  perform private.seed_tenant_fiscal_periods(_tid);


  -- (ط) إعدادات الشركة
  insert into public.company_settings (tenant_id, company_name, currency)
  values (_tid, _name, 'EGP')
  on conflict do nothing;



  _state := public.tenant_subscription_state(_tid);

  return jsonb_build_object(
    'tenant_id',        _tid,
    'slug',             _slug_out,
    'company_name',     _name,
    'owner_user_id',    _uid,
    'subscription',     _state,
    'trial_ends_at',    (select t.trial_ends_at from public.tenants t where t.id = _tid),
    'accounts_created', _acc,
    'roles_created',    _roles,
    'periods',          (select count(*) from public.fiscal_periods fp where fp.tenant_id = _tid),
    'posting_keys',     (select count(*) from public.posting_account_map m where m.tenant_id = _tid)
  );
end
$function$;



revoke execute on function private.provision_tenant_core(uuid, text, text, text, integer) from public, anon, authenticated;
