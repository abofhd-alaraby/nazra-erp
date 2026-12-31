-- CN21 — قيد تصحيحي لضريبة 21 إشعار دائن قديم.
--
-- القرار: **يُنفَّذ** — محمد قال «احنا قلنا البيانات تجريبية للاختبار».
-- البيانات تجريبية: مفيش إقرار حقيقي ولا عميل متأثر.
--
-- مقاس على بناء نضيف (نسخة من قاعدة postgres):
--   قبل : 2120 = -615,758.29 / -654,826.41
--   بعد : 2120 = -605,639.23 / -622,989.71   (الفرق +41,955.76)
--   القيود: 2 قيد · 4 سطور · مدين = دائن لكل مستأجر
--   الرجوع: بيرجّع الأرصدة لأصلها بالظبط
--
-- المشكلة: الإشعارات دي اترحّلت قبل CNVAT-01، فمافيش سطر ضريبة. الضريبة المرتجعة
-- (41,955.76) لسه واقفة على 2120 كأنها مستحقة.
--
-- الحساب: vat = amount × (invoice.tax_amount / invoice.subtotal)
--   شركة أولاد الشيخ   : 10 إشعارات · 72,820.00 · ضريبة 10,119.06
--   شركة النيل للدواجن : 11 إشعار   · 228,445.00 · ضريبة 31,836.70
--   الإجمالي           : 21 إشعار   · 301,265.00 · ضريبة 41,955.76
--
-- القيد: 2120 مدين / 1130 دائن — تخفيض الضريبة المستحقة وتخفيض ذمم العملاء بنفس المبلغ.
-- التاريخ: آخر يوم مفتوح في الفترة المفتوحة لكل مستأجر (مش تاريخ الإشعار — الفترات ممكن تكون اتقفلت).
--
-- لو الفترات اتقفلت كلها، الحزمة بترفض. مش بتفتح فترة مقفولة.

begin;

do $$
declare
  r record;
  v_period uuid;
  v_ar uuid;
  v_vat uuid;
  v_journal uuid;
  v_date date;
begin
  for r in
    select c.tenant_id,
           round(sum(c.amount * case when i.subtotal > 0 then i.tax_amount / i.subtotal else 0 end), 2) as vat,
           count(*) as notes
      from public.credit_notes c
      join public.invoices i on i.id = c.invoice_id
     where c.status = 'confirmed'
       and not exists (
         select 1 from public.journals j
           join public.journal_entries je on je.journal_id = j.id
           join public.chart_of_accounts ca on ca.id = je.account_id
          where j.source_type = 'credit_note'
            and j.source_id = c.id
            and ca.code = '2120'
       )
       -- ٧) منع التكرار: مفتاح ثابت لكل (شركة) — لو التصحيح اتعمل قبل كده، متعملوش تاني.
       and not exists (
         select 1 from public.journals j2
          where j2.source_type = 'credit_note_vat_fix'
            and j2.source_id = md5(c.tenant_id::text || ':cn21')::uuid
       )
     group by c.tenant_id
  loop
    if r.vat is null or r.vat <= 0 then continue; end if;

    -- الفترة اللي فيها النهاردة — القيد التصحيحي بيتحط في الفترة الجارية،
    -- مش في آخر فترة مفتوحة (الممكن تكون 2028) عشان التاريخ ما يطلعش بره الفترة.
    select id into v_period
      from public.fiscal_periods
     where tenant_id = r.tenant_id
       and coalesce(is_closed,false) = false
       and current_date between start_date and end_date
     order by start_date desc limit 1;

    if v_period is null then
      raise exception 'CN21_NO_CURRENT_PERIOD: مفيش فترة مفتوحة فيها النهاردة للمستأجر %', r.tenant_id;
    end if;
    v_date := current_date;

    select id into v_ar  from public.chart_of_accounts where tenant_id = r.tenant_id and code = '1130' limit 1;
    select id into v_vat from public.chart_of_accounts where tenant_id = r.tenant_id and code = '2120' limit 1;
    if v_ar is null or v_vat is null then
      raise exception 'CN21_MISSING_ACCOUNT: 1130 أو 2120 مش موجود للمستأجر %', r.tenant_id;
    end if;

    insert into public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                 source_type, source_id, is_posted, posted_at, total_debit, total_credit)
    values (r.tenant_id, v_period, v_date,
            'تصحيح ضريبة مرتجعات: ' || r.notes || ' إشعار دائن',
            'credit_note_vat_fix',
            -- ٧) مفتاح ثابت حسب الشركة — مش gen_random_uuid() اللي كان بيسمح بتصحيح
            -- تاني كل مرة الحزمة تتنفذ. ربط بـ(الشركة) لأن السطر ملخّص لكل شركة.
            md5(r.tenant_id::text || ':cn21')::uuid,
            true, now(), r.vat, r.vat)
    returning id into v_journal;

    insert into public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    values (r.tenant_id, v_journal, v_vat, 1, r.vat, 0, 'عكس ضريبة مرتجعات سابقة'),
           (r.tenant_id, v_journal, v_ar,  2, 0, r.vat, 'تخفيض ذمم العملاء بالضريبة');
  end loop;
end $$;

commit;
