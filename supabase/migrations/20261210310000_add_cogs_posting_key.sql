-- 20261210310000_add_cogs_posting_key.sql · sha256(lines 2..N) = e5afd6909e7a617bc263cce9e40f9736eee4e2ee40971b2cb79596222838f005
--
-- add_cogs_posting_key (v3) — ensure_logistics_posting_accounts: مسارين، ومفيش حساب جديد لمستأجر عنده دليل حسابات.
--
-- القاعدة (مكتوبة هنا عن قصد عشان اللي يقرا الملف بعدين يفهم ليه فيه مسارين):
--   * مستأجر عنده صفوف في chart_of_accounts: الحزمة **تربط** المفاتيح بحساباته الموجودة بكوده،
--     ومتضيفش أي حساب جديد خالص. لو مفتاح لقى أكتر من مرشح → raise استثناء ومتختارش لوحدها.
--     حسابين مخزون في شركة واحدة أسوأ من رسالة خطأ. لو مفتاح ملوش مرشح → يفضل غير مربوط ويتقال في الرد.
--   * مستأجر بصفر صفوف في chart_of_accounts: هو الوحيد اللي ياخد الترقيم الموحّد (أربع مفاتيح):
--     COGS 5100 (نفس كود حساب تكلفة المبيعات المستخدم على المنشورة) · INVENTORY 1.1.4 ·
--     GR_IR 2.1.5 · VAT_RECEIVABLE 1.1.6.
--
-- **PURCHASE_DISCOUNT مش في الحزمة عن قصد، ومتحطّش تاني:**
--   قياس على المنشورة: صفر دالة حيّة بتقرا المفتاح ده. الدالة الوحيدة اللي فيها النص هي الدالة دي نفسها.
--   خصم فاتورة المشتريات في الحيّ بيتخصم من الصافي (GR/IR) ومش بيتسجل على حساب خصم.
--   مفتاح في الخريطة محدش بيقراه بيوهم إن الحاجة متظبطة. لو ظهر مسار بيقراه، يتضاف ساعتها
--   بحساب حقيقي نوعه مصروف مقابل (contra-expense) وبكود من دليل الشركة — مش بكود من هنا.
--
-- مطابقات مسار الربط (بالاسم والنوع، مقاسة على المنشورة):
--   COGS           → account_type='expense' و name like '%تكلفة%'
--   INVENTORY      → account_type='asset'   و name like '%مخزون%'
--   GR_IR          → name like '%تسوية استلام%'
--   VAT_RECEIVABLE → account_type='asset'   و name like '%ضريبة المدخلات%'
--
-- التغيير عن الجسم الحيّ: زاد COGS (المفاتيح بقت أربعة)، وزاد مسار الربط بالحسابات الموجودة.
-- باقي الجسم (فحص المصادقة، فحص المستأجر، شكل الرد) زي ما هو.

BEGIN;

create or replace function public.ensure_logistics_posting_accounts()
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _unmapped jsonb := '[]'::jsonb;
  _existing int;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text; _n int;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  SELECT count(*) INTO _existing FROM public.chart_of_accounts WHERE tenant_id = _tenant;

  -- مسار أ: المستأجر عنده دليل حسابات → ربط فقط، بدون أي إنشاء
  IF _existing > 0 THEN
    FOR _row IN
      SELECT * FROM (VALUES
        ('COGS',           'account_type = ''expense'' AND name LIKE ''%تكلفة%''',           'expense'),
        ('INVENTORY',      'account_type = ''asset''   AND name LIKE ''%مخزون%''',           'asset'),
        ('GR_IR',          'name LIKE ''%تسوية استلام%''',                                    'liability'),
        ('VAT_RECEIVABLE', 'account_type = ''asset''   AND name LIKE ''%ضريبة المدخلات%''',  'asset')
      ) AS t(key, matcher, atype)
    LOOP
      _key := _row.key;

      IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
        CONTINUE;
      END IF;

      EXECUTE format('SELECT count(*) FROM public.chart_of_accounts WHERE tenant_id = $1 AND (%s)', _row.matcher)
        INTO _n USING _tenant;

      IF _n > 1 THEN
        RAISE EXCEPTION 'AMBIGUOUS_POSTING_ACCOUNT: مفتاح % لقى % حسابات مرشحة في دليل حسابات المستأجر. حدد الحساب الصح ومتسيبش الدالة تختار.', _key, _n
          USING ERRCODE = 'P0001';
      ELSIF _n = 1 THEN
        EXECUTE format('SELECT id FROM public.chart_of_accounts WHERE tenant_id = $1 AND (%s) LIMIT 1', _row.matcher)
          INTO _id USING _tenant;
        INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
        VALUES (_tenant, _key, _id, 'linked to the tenant''s existing account')
        ON CONFLICT DO NOTHING;
        _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
      ELSE
        _unmapped := _unmapped || jsonb_build_object('key', _key, 'reason', 'no_existing_candidate');
      END IF;
    END LOOP;

    RETURN jsonb_build_object('success', true, 'mode', 'link_existing',
                              'created', _created, 'linked', _linked, 'unmapped', _unmapped);
  END IF;

  -- مسار ب: مستأجر بلا أي حسابات → الترقيم الموحّد (أربع مفاتيح)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',      '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR',          '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE', '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('COGS',           '5100',  'تكلفة المبيعات',           'expense',   'debit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'mode', 'create_unified',
                            'created', _created, 'linked', _linked, 'unmapped', _unmapped);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;

do $v$
declare m text; k int;
begin
  select position('link_existing' in p.prosrc)::text,
         (length(p.prosrc) - length(replace(p.prosrc, 'PURCHASE_DISCOUNT', ''))) / 16
    into m, k
    from pg_proc p where p.oid = 'public.ensure_logistics_posting_accounts()'::regprocedure;
  raise notice 'VERIFY ensure_logistics_posting_accounts: current_user=% proacl=% link_existing_at=% purchase_discount_mentions=%',
    current_user,
    (select coalesce(array_to_string(proacl,' '),'<default>') from pg_proc where oid='public.ensure_logistics_posting_accounts()'::regprocedure),
    m, k;
  if coalesce(m,'0') = '0' then raise exception 'VERIFY: link_existing path missing'; end if;
  if coalesce(k,0) <> 0 then raise exception 'VERIFY: PURCHASE_DISCOUNT still present in body'; end if;
end
$v$;

COMMIT;
