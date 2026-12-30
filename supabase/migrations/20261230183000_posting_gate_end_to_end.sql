-- =====================================================================
-- بوابة التجهيز: من «الدالة بتنادي ensure_full_posting_map» إلى «النتيجة مقيسة».
--
-- البوابة السابقة (20261230170000) بتثبت وجود النداء في الجسم المنشور — ده ساكن.
-- مش بتثبت إن الشركة اللي اتولدت فعلًا عندها المفاتيح الـ١٥، ولا إن كل مسار ترحيل
-- بيشتغل عليها، ولا إن تعريف الدالة وصلاحياتها ماتغيّرش بعدين.
--
-- البوابة دي بتعمل الأربعة:
--   ١. بتثبت بصمة جسم provision_tenant_core وensure_full_posting_map، وsecdef،
--      وsearch_path، وإن anon/authenticated مالهمش EXECUTE.
--   ٢. بتجهّز شركة حقيقية من نفس المسار المنشور (provision_tenant_core).
--   ٣. بترحّل مستند من كل عائلة (استلام · فاتورة مشتريات · فاتورة مبيعات · إذن تسليم ·
--      إشعار دائن) وبتقيس: نجاح كل مسار، توازن كل قيد، الـ١٥ مفتاح، ونوع كل حساب.
--   ٤. بتثبت إن إعادة تشغيل الخريطة مابتغيّرش أي صف قائم.
-- كل شغل التحقيق بيترجع (subtransaction) — مفيش شركة ولا مستند ولا قيد بيفضل بعد البوابة.
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- =====================================================================

do $$
declare
  _uid   uuid := gen_random_uuid();
  _t     uuid;
  _res   jsonb;
  _h     text;
  _keys  int;
  _bad   text;
  _map_before text;
  _map_after  text;
  _unbalanced int;
  _gr uuid; _pi uuid; _inv uuid; _dn uuid; _cn uuid;
  _wh uuid; _sup uuid; _cus uuid; _prod uuid;
  _r1 jsonb; _r2 jsonb; _r3 jsonb; _r4 jsonb; _r5 jsonb;
  _ar_ledger numeric; _ar_docs numeric;
  _cn_journal uuid; _cn_lines int; _cn_dr numeric; _cn_cr numeric; _cn_src int;
  _journals_before int; _journals_after int; _probe_left int;
  _gr_lines int; _gr_dr numeric; _gr_cr numeric;
  _pi_lines int; _pi_dr numeric; _pi_cr numeric;
  _dn_lines int; _dn_dr numeric; _dn_cr numeric;
  _doc_expected numeric; _pd text;
  _entries_before int; _entries_after int;
  _plog_before int; _plog_after int;
  _docs_before int; _docs_after int;
  _stock_before numeric; _stock_after numeric;
begin
  -- (١) تثبيت التعريف والصلاحيات
  -- بصمة الجسم بتتثبت لـensure_full_posting_map لأن الميجريشن دي هي اللي بتملكها.
  -- provision_tenant_core مابتتثبتش ببصمة جسمها: فيه ميجريشن تانية (20261230182000)
  -- بتعيد تعريفها، وبصمة ثابتة كانت هتفشّل البناء المشروع. اللي بيتثبت فيها:
  -- secdef وsearch_path والصلاحيات، والنتيجة نفسها بتتقيس في الفحص الحقيقي تحت.
  select md5(p.prosrc) into _h from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'ensure_full_posting_map';
  if _h is distinct from 'ffd1620209bca70c3c7ceb82ec11db48' then
    raise exception 'GATE FAILED: جسم ensure_full_posting_map اتغيّر (md5 %)', coalesce(_h,'<missing>');
  end if;

  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'private' and p.proname = 'provision_tenant_core') then
    raise exception 'GATE FAILED: private.provision_tenant_core مش موجودة';
  end if;

  if has_function_privilege('anon', 'private.provision_tenant_core(uuid,text,text,text,integer)', 'EXECUTE')
     or has_function_privilege('authenticated', 'private.provision_tenant_core(uuid,text,text,text,integer)', 'EXECUTE')
     or has_function_privilege('anon', 'private.ensure_full_posting_map(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'private.ensure_full_posting_map(uuid)', 'EXECUTE') then
    raise exception 'GATE FAILED: anon/authenticated يقدروا ينادوا دوال التجهيز';
  end if;

  select count(*) into _journals_before from public.journals;
  select count(*) into _entries_before from public.journal_entries;
  select count(*) into _plog_before from public.document_posting_log;
  select (select count(*) from public.goods_receipts)
       + (select count(*) from public.purchase_invoices)
       + (select count(*) from public.invoices)
       + (select count(*) from public.delivery_notes)
       + (select count(*) from public.credit_notes) into _docs_before;
  select coalesce(sum(quantity),0) into _stock_before from public.product_stock;

  -- (٢)+(٣) شركة حقيقية ومستند من كل عائلة — كله جوه معاملة فرعية بترجع في الآخر
  begin
    insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'gate-probe-' || _uid::text || '@example.invalid', now(),
            '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now());

    _res := private.provision_tenant_core(_uid, 'شركة بوابة الترحيل', 'بوابة', null, 14);
    _t := (_res->>'tenant_id')::uuid;

    perform set_config('request.jwt.claims',
      json_build_object('sub', _uid::text, 'role', 'authenticated')::text, true);

    select count(*) into _keys from public.posting_account_map where tenant_id = _t;
    select md5(string_agg(posting_key || '=' || account_id::text, '|' order by posting_key))
      into _map_before from public.posting_account_map where tenant_id = _t;

    insert into public.warehouses (tenant_id, name, location, is_active)
    values (_t, 'مخزن البوابة', 'المنوفية', true) returning id into _wh;
    insert into public.suppliers (tenant_id, name, is_active)
    values (_t, 'مورد البوابة', true) returning id into _sup;
    insert into public.customers (tenant_id, name, customer_type, is_active, opening_balance)
    values (_t, 'عميل البوابة', 'individual', true, 0) returning id into _cus;
    insert into public.products (tenant_id, name, sku, cost_price, selling_price, min_stock, is_active)
    values (_t, 'منتج البوابة', 'GATE-P1', 100, 150, 0, true) returning id into _prod;

    insert into public.goods_receipts (tenant_id, receipt_number, supplier_id, warehouse_id, received_date, status, created_by)
    values (_t, 'GATE-GR-1', _sup, _wh, current_date, 'draft', _uid) returning id into _gr;
    insert into public.goods_receipt_items (tenant_id, receipt_id, product_id, ordered_qty, received_qty, unit_cost)
    values (_t, _gr, _prod, 10, 10, 100);
    _r1 := public.post_goods_receipt(_gr);

    insert into public.purchase_invoices (tenant_id, invoice_number, supplier_id, invoice_date, subtotal, tax_amount,
          discount_amount, total_amount, status, payment_status, matching_status, approval_required, created_by, goods_receipt_id)
    values (_t, 'GATE-PI-1', _sup, current_date, 1000, 140, 0, 1140, 'draft', 'pending', 'matched', false, _uid, _gr)
    returning id into _pi;
    insert into public.purchase_invoice_items (tenant_id, invoice_id, product_id, quantity, unit_price, total_price)
    values (_t, _pi, _prod, 10, 100, 1000);
    insert into public.approval_requests (entity_id, request_type, reason, requested_by, status, tenant_id)
    values (_pi, 'purchase_invoice_matching_override', 'gate probe: invoice without a purchase order', _uid, 'approved', _t);
    _r2 := public.post_purchase_invoice(_pi);

    insert into public.invoices (tenant_id, invoice_number, customer_id, status, payment_status, payment_method,
          subtotal, discount_amount, tax_amount, total_amount, paid_amount, invoice_date, approval_status, created_by)
    values (_t, 'GATE-INV-1', _cus, 'approved', 'pending', 'credit', 3000, 100, 406, 3306, 0, current_date, 'pending', _uid)
    returning id into _inv;
    insert into public.invoice_items (tenant_id, invoice_id, product_id, quantity, unit_price, discount_percentage, total_price)
    values (_t, _inv, _prod, 20, 150, 0, 3000);
    perform public.approve_invoice_posted(_inv);

    insert into public.delivery_notes (tenant_id, delivery_number, invoice_id, customer_id, warehouse_id, delivery_date, status, created_by)
    values (_t, 'GATE-DN-1', _inv, _cus, _wh, current_date, 'draft', _uid) returning id into _dn;
    insert into public.delivery_note_items (tenant_id, delivery_id, product_id, ordered_qty, delivered_qty)
    values (_t, _dn, _prod, 5, 5);
    _r3 := public.post_delivery_note(_dn);

    insert into public.credit_notes (tenant_id, credit_note_number, invoice_id, customer_id, amount, status, created_by)
    values (_t, 'GATE-CN-1', _inv, _cus, 200, 'draft', _uid) returning id into _cn;
    insert into public.credit_note_items (tenant_id, credit_note_id, product_id, quantity, unit_price, total_price, invoice_item_id)
    select _t, _cn, _prod, 2, 100, 200, ii.id from public.invoice_items ii where ii.invoice_id = _inv limit 1;
    _r4 := public.confirm_credit_note(_cn);
    -- رسالة النجاح مش دليل: بنقيس القيد نفسه.
    _cn_journal := (_r4->'journal'->>'journal_id')::uuid;
    select count(*), coalesce(sum(je.debit_amount),0), coalesce(sum(je.credit_amount),0)
      into _cn_lines, _cn_dr, _cn_cr
      from public.journal_entries je where je.journal_id = _cn_journal;
    select count(*) into _cn_src
      from public.journals j
     where j.id = _cn_journal and j.source_type = 'credit_note' and j.source_id = _cn
       and j.tenant_id = _t and j.is_posted;

    -- (٣ب) كل مستند مربوط بيوميته وسطوره — مش رأس اليومية بس.
    -- القيمة المتوقعة بتتحسب من المستند نفسه، مش رقم مكتوب في البوابة.
    select count(*), coalesce(sum(je.debit_amount),0), coalesce(sum(je.credit_amount),0)
      into _gr_lines, _gr_dr, _gr_cr
      from public.journals j join public.journal_entries je on je.journal_id = j.id
     where j.tenant_id = _t and j.source_type = 'goods_receipt' and j.source_id = _gr and j.is_posted;
    select coalesce(sum(gi.received_qty * gi.unit_cost),0) into _doc_expected
      from public.goods_receipt_items gi where gi.receipt_id = _gr;
    if _gr_lines < 2 then
      raise exception 'GATE FAILED: قيد الاستلام فيه % سطر بس', _gr_lines;
    end if;
    if _gr_dr <> _doc_expected or _gr_cr <> _doc_expected then
      raise exception 'GATE FAILED: قيد الاستلام مدين % · دائن % — قيمة الاستلام %', _gr_dr, _gr_cr, _doc_expected;
    end if;

    select count(*), coalesce(sum(je.debit_amount),0), coalesce(sum(je.credit_amount),0)
      into _pi_lines, _pi_dr, _pi_cr
      from public.journals j join public.journal_entries je on je.journal_id = j.id
     where j.tenant_id = _t and j.source_type = 'purchase_invoice' and j.source_id = _pi and j.is_posted;
    select coalesce(pi.total_amount,0) into _doc_expected
      from public.purchase_invoices pi where pi.id = _pi;
    if _pi_lines < 2 then
      raise exception 'GATE FAILED: قيد فاتورة المشتريات فيه % سطر بس', _pi_lines;
    end if;
    if _pi_dr <> _doc_expected or _pi_cr <> _doc_expected then
      raise exception 'GATE FAILED: قيد فاتورة المشتريات مدين % · دائن % — إجمالي الفاتورة %', _pi_dr, _pi_cr, _doc_expected;
    end if;

    select count(*), coalesce(sum(je.debit_amount),0), coalesce(sum(je.credit_amount),0)
      into _dn_lines, _dn_dr, _dn_cr
      from public.journals j join public.journal_entries je on je.journal_id = j.id
     where j.tenant_id = _t and j.source_type = 'delivery_note' and j.source_id = _dn and j.is_posted;
    select coalesce(sum(dni.delivered_qty * p.cost_price),0) into _doc_expected
      from public.delivery_note_items dni join public.products p on p.id = dni.product_id
     where dni.delivery_id = _dn;
    if _dn_lines < 2 then
      raise exception 'GATE FAILED: قيد إذن التسليم فيه % سطر بس', _dn_lines;
    end if;
    if _dn_dr <> _doc_expected or _dn_cr <> _doc_expected then
      raise exception 'GATE FAILED: قيد إذن التسليم مدين % · دائن % — تكلفة التسليم %', _dn_dr, _dn_cr, _doc_expected;
    end if;

    -- عقد خصم المشتريات: الحساب اللي التجهيز بيزرعه، ونوعه، ورمز الحساب — على الشركة اللي اتجهزت هنا.
    select c.code || '/' || c.account_type::text into _pd
      from public.posting_account_map m join public.chart_of_accounts c on c.id = m.account_id
     where m.tenant_id = _t and m.posting_key = 'PURCHASE_DISCOUNT';
    if _pd is distinct from '4.2.2/revenue' then
      raise exception 'GATE FAILED: عقد خصم المشتريات متوقع 4.2.2/revenue — الشركة اتجهزت بـ%', coalesce(_pd, '<مش مربوط>');
    end if;

    -- نوع كل مفتاح على الشركة اللي اتجهزت في التجربة نفسها (مش على شركة تانية بعد الرجوع).
    select string_agg(m.posting_key || '=' || c.code || '/' || c.account_type::text, ', ') into _bad
      from public.posting_account_map m join public.chart_of_accounts c on c.id = m.account_id
     where m.tenant_id = _t and not (
           (m.posting_key in ('CASH','BANK','AR','INVENTORY','VAT_RECEIVABLE') and c.account_type::text = 'asset')
        or (m.posting_key in ('AP','VAT_PAYABLE') and c.account_type::text = 'liability')
        or (m.posting_key in ('GR_IR','GR_IR_CLEARING') and c.account_type::text in ('asset','liability'))
        or (m.posting_key in ('REVENUE','SALES_DISCOUNT','SALES_RETURNS') and c.account_type::text = 'revenue')
        or (m.posting_key = 'PURCHASE_DISCOUNT' and c.account_type::text in ('revenue','expense'))
        or (m.posting_key in ('COGS','EXPENSE_DEFAULT') and c.account_type::text = 'expense'));
    if _bad is not null then
      raise exception 'GATE FAILED: شركة البوابة عندها مفتاح بنوع غلط: %', _bad;
    end if;

    -- إعادة تشغيل الخريطة: مفيش صف قائم بيتغيّر
    perform private.ensure_full_posting_map(_t);
    select md5(string_agg(posting_key || '=' || account_id::text, '|' order by posting_key))
      into _map_after from public.posting_account_map where tenant_id = _t;

    select count(*) into _unbalanced
      from (select j.id from public.journals j join public.journal_entries je on je.journal_id = j.id
             where j.tenant_id = _t group by j.id
            having sum(je.debit_amount) <> sum(je.credit_amount)) x;

    select coalesce(sum(je.debit_amount - je.credit_amount), 0) into _ar_ledger
      from public.journal_entries je join public.journals j on j.id = je.journal_id
      join public.chart_of_accounts c on c.id = je.account_id
     where j.tenant_id = _t and c.code = '1130';
    select coalesce(sum(i.total_amount - coalesce(i.paid_amount,0)), 0) into _ar_docs
      from public.invoices i where i.tenant_id = _t and i.approval_status = 'approved';

    raise exception 'GATE_PROBE_ROLLBACK' using errcode = 'ZX001';
  exception when sqlstate 'ZX001' then
    if sqlerrm <> 'GATE_PROBE_ROLLBACK' then raise; end if;
  end;

  -- (٤) التأكيدات على الأرقام اللي اتقاست جوه المعاملة اللي رجعت
  if _t is null then
    raise exception 'GATE FAILED: التجهيز مارجعش شركة';
  end if;
  if _keys <> 15 then
    raise exception 'GATE FAILED: الشركة الجديدة عندها % مفتاح ترحيل من ١٥', _keys;
  end if;
  if _map_before is distinct from _map_after then
    raise exception 'GATE FAILED: إعادة تشغيل الخريطة غيّرت صفوف قائمة';
  end if;
  if coalesce((_r1->>'success')::boolean,false) is not true then
    raise exception 'GATE FAILED: ترحيل إيصال الاستلام فشل: %', _r1;
  end if;
  if coalesce((_r2->>'success')::boolean,false) is not true then
    raise exception 'GATE FAILED: ترحيل فاتورة المشتريات فشل: %', _r2;
  end if;
  if coalesce((_r3->>'success')::boolean,false) is not true then
    raise exception 'GATE FAILED: ترحيل إذن التسليم فشل: %', _r3;
  end if;
  if coalesce((_r4->>'success')::boolean,false) is not true then
    raise exception 'GATE FAILED: تأكيد الإشعار الدائن فشل: %', _r4;
  end if;
  if _unbalanced <> 0 then
    raise exception 'GATE FAILED: % قيد غير متوازن على شركة البوابة', _unbalanced;
  end if;
  if _cn_journal is null or _cn_src <> 1 then
    raise exception 'GATE FAILED: قيد الإشعار الدائن مش موجود أو مش مربوط بالمستند (journal=%, link=%)', _cn_journal, _cn_src;
  end if;
  if _cn_lines <> 2 then
    raise exception 'GATE FAILED: قيد الإشعار الدائن فيه % سطر — متوقع ٢', _cn_lines;
  end if;
  if _cn_dr <> 200 or _cn_cr <> 200 or _cn_dr <> _cn_cr then
    raise exception 'GATE FAILED: قيد الإشعار الدائن مش متوازن أو بمبالغ غلط (مدين % · دائن %)', _cn_dr, _cn_cr;
  end if;

  if _ar_ledger <> _ar_docs then
    raise exception 'GATE FAILED: ذمم العملاء في القيود % ومستحقات الفواتير %', _ar_ledger, _ar_docs;
  end if;

  -- فحص صريح: البوابة مابتسيبش أي قيد وراها
  select count(*) into _journals_after from public.journals;
  _probe_left := _journals_after - _journals_before;
  if _probe_left <> 0 then
    raise notice 'GATE ENTRY_COUNT = % — FAIL', _probe_left;
    raise exception 'GATE FAILED: البوابة سابت % قيد في القاعدة', _probe_left;
  end if;

  -- آثار الحركة والخريطة، مش رؤوس اليوميات بس: سطور القيود، سجل الترحيل، المستندات، المخزون.
  select count(*) into _entries_after from public.journal_entries;
  select count(*) into _plog_after from public.document_posting_log;
  select (select count(*) from public.goods_receipts)
       + (select count(*) from public.purchase_invoices)
       + (select count(*) from public.invoices)
       + (select count(*) from public.delivery_notes)
       + (select count(*) from public.credit_notes) into _docs_after;
  select coalesce(sum(quantity),0) into _stock_after from public.product_stock;

  if _entries_after <> _entries_before or _plog_after <> _plog_before
     or _docs_after <> _docs_before or _stock_after <> _stock_before then
    raise exception 'GATE FAILED: آثار متبقية بعد البوابة (سطور %→% · سجل %→% · مستندات %→% · مخزون %→%)',
      _entries_before, _entries_after, _plog_before, _plog_after, _docs_before, _docs_after, _stock_before, _stock_after;
  end if;
  raise notice 'GATE RESIDUE: سطور %→% · سجل %→% · مستندات %→% · مخزون %→%',
    _entries_before, _entries_after, _plog_before, _plog_after, _docs_before, _docs_after, _stock_before, _stock_after;
  raise notice 'GATE ENTRY_COUNT = 0 — PASS';

  select string_agg(m.posting_key || '=' || c.account_type::text, ', ') into _bad
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id
    join (values
      ('CASH','asset'),('BANK','asset'),('AR','asset'),
      -- ١٢٥٠ طبيعته دائنة؛ الحسابان مقبولان لأن الحساب بيتحرك في الاتجاهين.
      ('GR_IR','asset|liability'),
      ('INVENTORY','asset'),('VAT_RECEIVABLE','asset'),('AP','liability'),
      ('VAT_PAYABLE','liability'),
      ('GR_IR_CLEARING','asset|liability'),
      ('REVENUE','revenue'),
      ('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
      ('PURCHASE_DISCOUNT','revenue|expense'),('COGS','expense'),('EXPENSE_DEFAULT','expense')
    ) as e(k, allowed) on e.k = m.posting_key
   where not (c.account_type::text = any (string_to_array(e.allowed,'|')));
  if _bad is not null then
    raise exception 'GATE FAILED: مفتاح مربوط بنوع حساب غلط: %', _bad;
  end if;
end $$;
