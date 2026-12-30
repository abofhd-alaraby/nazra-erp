-- =====================================================================
-- خريطة الترحيل: الباكفيل كان بيضيف صفر مفاتيح لشركة موجودة.
--
-- المقيس (2026-12-30، بناء `main` + حزمة خريطة الترحيل):
--   · شركة موجودة قبل الحزمة: ١١ مفتاحًا، ومنهم SALES_DISCOUNT → 4100 (حساب الإيراد نفسه).
--   · بعد `select private.ensure_full_posting_map(id) from tenants`:
--     العدد فضل ١١، وINVENTORY لسه NULL، وترحيل إيصال الاستلام لسه بيرجع
--     {"error":"missing_account_mapping","detail":{"INVENTORY":null}}.
--   · السبب: الدالة في الحزمة بتغطي ١٠ مفاتيح بس، والخمسة الباقية
--     (INVENTORY · VAT_RECEIVABLE · GR_IR_CLEARING · PURCHASE_DISCOUNT · SALES_RETURNS)
--     مكتوبة جوه provision_tenant_core للشركات الجديدة فقط، فالباكفيل مابيوصلهمش.
--     وكمان كل مفتاح بيتضاف بس لو حسابه بالكود موجود، فشركة ناقصها حساب بتفضل ناقصة مفتاح.
--
-- قيد مقيس على المنشورة (2026-12-30): شركتان عندهم GR_IR_CLEARING مربوط بـ1250 ونوعه asset،
-- والحساب 2.1.5 مش موجود خالص، وposting_map_health بتستثني الزوج GR_IR + GR_IR_CLEARING
-- من فحص التكرار صريحًا. فالمفتاح ده **مش** بيتزرع على حساب جديد: بيروح على نفس حساب GR_IR،
-- والبوابة بتقبل نوعه asset أو liability. تصنيف ١٢٥٠ نفسه (أصل ولا التزام) بند منفصل،
-- مش قرار ميجريشن.
--
-- الإصلاح: الدالة بقت هي المالك الوحيد للمفاتيح الـ١٥ — بتنشئ الحساب لو مش موجود
-- بنوعه ورصيده الطبيعي، وبتحط المفتاح، وبتحترم أي صف موجود (ON CONFLICT DO NOTHING).
-- مفيش صف موجود بيتغيّر. الباكفيل بيشغّلها على كل الشركات، وبعده بوابة بتتأكد إن
-- كل شركة عندها الـ١٥ وإن نوع كل حساب مطابق للمتوقع.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- =====================================================================

-- سجل الباكفيل: بيسجّل بالظبط الصفوف اللي الحزمة ضافتها، عشان التراجع يشيلها هي بس.
create table if not exists public.posting_map_backfill_log (
  tenant_id    uuid not null references public.tenants(id) on delete cascade,
  posting_key  text not null,
  backfill_run uuid not null,
  applied_at   timestamptz not null default now(),
  primary key (tenant_id, posting_key, backfill_run)
);
alter table public.posting_map_backfill_log enable row level security;
revoke all on public.posting_map_backfill_log from anon, authenticated;

create or replace function private.ensure_full_posting_map(p_tenant uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  _added text[];
begin
  if p_tenant is null then
    raise exception 'ENSURE_MAP: tenant is null';
  end if;

  -- الحسابات: كل كود بنوعه ورصيده الطبيعي، يتعمل بس لو مش موجود لنفس الشركة.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select p_tenant, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1110', 'النقدية',                            'asset',     'debit'),
      ('1120', 'البنوك',                              'asset',     'debit'),
      ('1130', 'ذمم العملاء',                         'asset',     'debit'),
      ('1250', 'حساب تسوية استلام البضاعة',           'liability', 'credit'),
      ('1.1.4','المخزون',                             'asset',     'debit'),
      ('1.1.6','ضريبة قيمة مضافة (مدخلات)',           'asset',     'debit'),
      ('2110', 'ذمم الموردين',                        'liability', 'credit'),
      ('2120', 'ضريبة قيمة مضافة (مخرجات)',           'liability', 'credit'),
      ('4100', 'إيرادات المبيعات',                    'revenue',   'credit'),
      ('4110', 'خصم مسموح به',                        'revenue',   'debit'),
      ('4.2.2','خصم المشتريات المكتسب',               'revenue',   'credit'),
      ('5100', 'تكلفة المبيعات',                      'expense',   'debit'),
      ('5900', 'مصروفات أخرى',                        'expense',   'debit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = p_tenant and c.code = v.code);

  -- المفاتيح: الـ١٥ كلهم، وكل مفتاح على حسابه بالكود.
  with ins as (
    insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
    select p_tenant, m.pkey, c.id, m.descr
      from (values
        ('CASH',            '1110',  'النقدية'),
        ('BANK',            '1120',  'البنوك'),
        ('AR',              '1130',  'ذمم العملاء'),
        ('GR_IR',           '1250',  'حساب تسوية استلام البضاعة'),
        ('INVENTORY',       '1.1.4', 'المخزون'),
        ('VAT_RECEIVABLE',  '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
        ('AP',              '2110',  'ذمم الموردين'),
        ('VAT_PAYABLE',     '2120',  'ضريبة قيمة مضافة (مخرجات)'),
        ('GR_IR_CLEARING',  '1250',  'بضاعة في الطريق (وسيط)'),
        ('REVENUE',         '4100',  'إيرادات المبيعات'),
        ('SALES_DISCOUNT',  '4110',  'خصم مسموح به'),
        ('SALES_RETURNS',   '4100',  'مرتجعات المبيعات'),
        ('PURCHASE_DISCOUNT','4.2.2','خصم المشتريات المكتسب'),
        ('COGS',            '5100',  'تكلفة المبيعات'),
        ('EXPENSE_DEFAULT', '5900',  'مصروفات أخرى')
      ) as m(pkey, code, descr)
      join public.chart_of_accounts c on c.tenant_id = p_tenant and c.code = m.code
    on conflict (tenant_id, posting_key) do nothing
    returning tenant_id, posting_key
  )
  select coalesce(array_agg(posting_key), '{}'::text[]) into _added from ins;

  -- بيسجّل بس جوه رن الباكفيل. أي نداء تاني (زي provision_tenant_core لشركة جديدة)
  -- بيضيف المفاتيح عادي وبلا سجل، فالتراجع مابيمسحش خريطة شركة عمرها ما كانت جزء منه.
  if coalesce(current_setting('nazra.posting_map_backfill', true), '') = 'on'
     and coalesce(array_length(_added, 1), 0) > 0 then
    insert into public.posting_map_backfill_log (tenant_id, posting_key, backfill_run)
    select p_tenant, k, nullif(current_setting('nazra.posting_map_backfill_run', true), '')::uuid
      from unnest(_added) as k
    on conflict do nothing;
  end if;
end $$;

-- باكفيل لكل الشركات القائمة — السجل بيتكتب في رن الميجريشن دي بس.
-- كتلة واحدة عشان الـGUC المحلي يفضل شغال حوالين كل النداءات (لو اتقسم لسطور،
-- كل سطر معاملة لوحده والقيمة بتضيع).
do $$
declare
  _t uuid;
begin
  perform set_config('nazra.posting_map_backfill', 'on', true);
  perform set_config('nazra.posting_map_backfill_run', 'b7c1e0d4-0000-4000-8000-000000180001', true);
  for _t in select id from public.tenants loop
    perform private.ensure_full_posting_map(_t);
  end loop;
  perform set_config('nazra.posting_map_backfill', 'off', true);
  perform set_config('nazra.posting_map_backfill_run', '', true);
end $$;

-- بوابة: كل شركة عندها الـ١٥، وكل مفتاح على نوع الحساب المتوقع.
do $$
declare
  _r record;
  _missing text;
  _bad text;
  _n int;
begin
  -- قاعدة بلا شركات: مفيش خريطة تُغطّى، والباكفيل فوقتها بيمرّ على صفر شركة.
  -- الحالة دي مش فشل، لكنها بتتقال بالنص في اللوج عشان محدش يقراها نجاح كامل.
  if not exists (select 1 from public.tenants) then
    raise notice 'GATE: قاعدة بلا شركات — مفيش خريطة تُغطّى، البوابة بتعدّي فاضية';
    return;
  end if;

  for _r in select t.id, t.name,
                   (select count(*) from public.posting_account_map m where m.tenant_id = t.id) as key_count
              from public.tenants t loop
    if _r.key_count < 15 then
      raise exception 'GATE FAILED: الشركة % عندها % مفتاح ترحيل من ١٥', _r.name, _r.key_count;
    end if;
  end loop;

  select string_agg(x.k, ', ') into _missing
    from (values ('AP'),('AR'),('BANK'),('CASH'),('COGS'),('EXPENSE_DEFAULT'),('GR_IR'),
                 ('GR_IR_CLEARING'),('INVENTORY'),('PURCHASE_DISCOUNT'),('REVENUE'),
                 ('SALES_DISCOUNT'),('SALES_RETURNS'),('VAT_PAYABLE'),('VAT_RECEIVABLE')) as x(k)
   where not exists (select 1 from public.posting_account_map m where m.posting_key = x.k);
  if _missing is not null then
    raise exception 'GATE FAILED: مفاتيح مش موجودة في أي شركة: %', _missing;
  end if;

  -- شركة بلا خريطة خالص = فشل، مش تحذير
  select count(*) into _n from public.tenants t
   where not exists (select 1 from public.posting_account_map m where m.tenant_id = t.id);
  if _n > 0 then
    raise exception 'GATE FAILED: % شركة بلا أي مفتاح ترحيل بعد الباكفيل', _n;
  end if;

  select string_agg(m.posting_key || '=' || c.account_type::text, ', ') into _bad
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id
    join (values
      ('CASH','{asset}'),('BANK','{asset}'),('AR','{asset}'),
      -- ١٢٥٠ طبيعته دائنة (بضاعة مستلمة قبل الفاتورة). الحسابان مقبولان عن قصد
      -- لأن الحساب بيتحرك في الاتجاهين، وتصنيفه النهائي قرار محاسبي منفصل.
      ('GR_IR','{asset,liability}'),
      ('INVENTORY','{asset}'),('VAT_RECEIVABLE','{asset}'),('AP','{liability}'),
      ('VAT_PAYABLE','{liability}'),
      -- الحسابان مقبولان عن قصد: على المنشورة الزوج مربوط بـ1250 (asset)،
      -- وتصنيف ١٢٥٠ قرار محاسبي منفصل.
      ('GR_IR_CLEARING','{asset,liability}'),
      ('REVENUE','{revenue}'),('SALES_DISCOUNT','{revenue}'),('SALES_RETURNS','{revenue}'),
      -- ٤.٢.٢ بيقلّل التكلفة مش إيراد: الحسابان مقبولان عن قصد لأن الحساب بيتحرك في الاتجاهين.
      ('PURCHASE_DISCOUNT','{revenue,expense}'),('COGS','{expense}'),('EXPENSE_DEFAULT','{expense}')
    ) as e(k, allowed) on e.k = m.posting_key
   where not (c.account_type::text = any (e.allowed::text[]));
  if _bad is not null then
    raise exception 'GATE FAILED: مفتاح مربوط بنوع حساب غلط: %', _bad;
  end if;
end $$;
