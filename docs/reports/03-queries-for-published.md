`head = 77829e2e15ab44f72d83ff51d3d24fbccbdf62b4 (main) · قايمة استعلامات للقراءة على المنشورة · ٣٠ ديسمبر ٢٠٢٦`

# قايمة الاستعلامات المطلوبة على القاعدة المنشورة

**كلها `SELECT` بس. صفر كتابة، صفر DDL، صفر `EXPLAIN ANALYZE` (بتنفّذ).**
**كل استعلام مكتوب جنبه: السؤال اللي بيجاوبه، والبند اللي بيقفله، وإيه اللي يتعمل بالنتيجة.**

---

## Q1 · DOC-01 — البيع بلا حركة مخزون

**السؤال:** كام فاتورة معتمدة بلا إشعار تسليم، وموزعين إزاي على الشهور؟

```sql
select date_trunc('month', i.invoice_date)::date                as month,
       count(*)                                                 as approved_invoices,
       count(*) filter (where not exists (select 1 from delivery_notes d where d.invoice_id = i.id)) as without_delivery_note,
       count(*) filter (where exists     (select 1 from delivery_notes d where d.invoice_id = i.id)) as with_delivery_note
  from invoices i
 where i.status in ('approved','completed')
 group by 1 order by 1;
```

**بيفتح:** DOC-01 · **النتيجة المتوقعة من لقطة ٢٨ ديسمبر:** ١٥٩/١٧٥، ديسمبر ٢٠/٢٥.
**يتعمل بيها:** لو النسبة في ديسمبر لسه عالية ⇒ البند مستمر مش تاريخي.

---

## Q2 · DOC-01 — منتجات اتقالت وماخرجتش من الدفتر ولا مرة

**السؤال:** منتجات الفواتير اللي بلا إشعار — كام واحد منهم مالهوش أي حركة خروج في أي وقت؟

```sql
with inv as (
  select i.id from invoices i
   where i.status in ('approved','completed')
     and not exists (select 1 from delivery_notes d where d.invoice_id = i.id)
), prods as (
  select distinct ii.product_id from invoice_items ii join inv on inv.id = ii.invoice_id
   where ii.product_id is not null
)
select count(*) as products,
       count(*) filter (where not exists (
         select 1 from stock_movements s
          where s.product_id = p.product_id and s.movement_type = 'out')) as never_moved_out
  from prods p;
```

**بيفتح:** DOC-01 · **المتوقع:** ٧٩ منتج، ٦٦ منهم بلا خروج.

---

## Q3 · DOC-01 — هل فيه مسار بيولّد إشعار تسليم تلقائي؟

**السؤال:** الفواتير والإشعارات جاية من أوامر بيع ولا بتتعمل يدوي؟

```sql
select count(*) filter (where order_id is not null) as with_order,
       count(*)                                     as total
  from invoices where status in ('approved','completed');

select count(*) filter (where sales_order_id is not null) as from_order,
       count(*)                                          as total
  from delivery_notes;
```

**بيفتح:** تفسير DOC-01 · **المتوقع:** صفر في الاتنين ⇒ مفيش مسار تلقائي، الإشعار اختياري.

---

## Q4 · DOC-02 — صافي 5100

**السؤال:** إيه اللي اتسجل على حساب تكلفة المبيعات، ومن أنهي مستند؟

```sql
select j.source_type                                  as source,
       count(*)                                       as lines,
       round(sum(je.debit_amount), 2)                 as debit,
       round(sum(je.credit_amount), 2)                as credit,
       round(sum(je.debit_amount) - sum(je.credit_amount), 2) as net
  from journal_entries je
  join journals j          on j.id = je.journal_id
  join chart_of_accounts c on c.id = je.account_id
 where c.code = '5100'
 group by 1 order by 1;
```

**بيفتح:** DOC-02 · **المتوقع:** `delivery_note` 16 سطر مدين 191,350 · `credit_note_inventory` 21 سطر دائن 227,388 · صافي −36,038.
**يتعمل بيها:** لو الصافي اتغيّر عن اللقطة، يتكتب الرقمين بالتاريخين — **مش يتختار الأنسب**.

---

## Q5 · COST-02 — هل التكلفة مثبّتة ولا لحظية؟

**السؤال:** فيه أي عمود تكلفة على بنود المستندات؟

```sql
select table_name, column_name
  from information_schema.columns
 where table_schema = 'public'
   and table_name in ('invoice_items','delivery_note_items','credit_note_items')
   and column_name ilike '%cost%'
 order by 1, 2;
```

**بيفتح:** COST-02 · **المتوقع:** **صفر صف** ⇒ مفيش تثبيت، والتكلفة بتتقرا لحظيًا.

---

## Q6 · COST-03 — طابور التكلفة غير المؤكدة

**السؤال:** `COST_BASIS_UNCONFIRMED` اشتغل ولا لسه؟

```sql
select status, count(*) from document_posting_log group by 1 order by 2 desc;

select count(*) as cost_unconfirmed_failures
  from document_posting_log
 where reason like 'COST_BASIS_UNCONFIRMED%';
```

**بيفتح:** COST-03 · **المتوقع:** ٣٠٤ كلهم `posted`، وصفر فشل ⇒ الطابور عمره ما اشتغل.

---

## Q7 · ACC-01 — حسابات بره الشجرة

**السؤال:** أنهي حسابات مالهاش أب؟

```sql
select code, name, account_type, count(*) as rows_per_code
  from chart_of_accounts
 where parent_id is null
 group by 1, 2, 3
 order by 1;
```

**بيفتح:** ACC-01 · **المتوقع:** ١٠٠٠ · ٢٠٠٠ · ٣٠٠٠ · ٤٠٠٠ · ٥٠٠٠ (جذور مشروعة) + **١٢٥٠ · ١٢٩٠ · ٤١٢٠** (يتيمين).

---

## Q8 · DOC-06 — كل مستند نهائي عنده قيده؟

**السؤال:** فيه مستند وصل حالته النهائية وماوصلهاش بقيده؟

```sql
select 'invoice' as doc, count(*) as terminal,
       count(*) filter (where not exists (
         select 1 from journals j where j.source_type = 'invoice' and j.source_id = i.id)) as without_journal
  from invoices i where i.status in ('approved','completed')
union all
select 'delivery_note', count(*), count(*) filter (where not exists (
         select 1 from journals j where j.source_type = 'delivery_note' and j.source_id = d.id))
  from delivery_notes d
union all
select 'credit_note', count(*), count(*) filter (where not exists (
         select 1 from journals j where j.source_type in ('credit_note','credit_note_inventory') and j.source_id = c.id))
  from credit_notes c where c.status = 'confirmed'
union all
select 'purchase_invoice', count(*), count(*) filter (where not exists (
         select 1 from journals j where j.source_type = 'purchase_invoice' and j.source_id = p.id))
  from purchase_invoices p
union all
select 'goods_receipt', count(*), count(*) filter (where not exists (
         select 1 from stock_movements s where s.reference_type = 'goods_receipt' and s.reference_id = g.id))
  from goods_receipts g;
```

**بيفتح:** DOC-06 · **المتوقع:** عمود `without_journal` = صفر في كل الصفوف.

---

## Q9 · DOC-07 — الدفتر = الرصيد؟

**السؤال:** فيه منتج رصيده مش مساوي مجموع حركاته؟

```sql
with mv as (
  select product_id, sum(case when movement_type = 'in' then quantity else -quantity end) as ledger
    from stock_movements group by 1
), st as (
  select product_id, sum(quantity) as balance from product_stock group by 1
)
select count(*) as products,
       count(*) filter (where coalesce(mv.ledger,0) <> coalesce(st.balance,0)) as diverging
  from st left join mv using (product_id);
```

**بيفتح:** DOC-07 · **المتوقع:** ٨٠ منتج، صفر انحراف.

---

## Q10 · DOC-04 — طبقة الطباعة

```sql
select 'tenant_pdf_profiles' as t, count(*) from tenant_pdf_profiles
union all select 'tenant_pdf_assets',   count(*) from tenant_pdf_assets
union all select 'pdf_export_jobs',     count(*) from pdf_export_jobs
union all select 'report_templates',    count(*) from report_templates
union all select 'export_templates',    count(*) from export_templates;

select table_name, column_name
  from information_schema.columns
 where table_schema = 'public' and column_name ilike '%sign%';
```

**بيفتح:** DOC-04 · **المتوقع:** صفر في الخمسة، وصفر عمود توقيع.

---

## Q11 · البيئة — الحارس موجود ومفعّل؟

**السؤال:** `trg_nz_stock_guard` موجود ومفعّل على المنشورة؟

```sql
select tgname, tgenabled::text, tgrelid::regclass::text as tbl, tgfoid::regproc::text as fn
  from pg_trigger
 where tgname in ('trg_nz_stock_guard','trg_nz_stock_balance');

select count(*) as private_functions
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'private';
```

**بيفتح:** توثيق البيئة · **المتوقع:** الاتنين موجودين و`tgenabled='O'`، و١٨ دالة `private`.

---

## Q12 · STK-02 — هل الحالة اللي بتفعّل القصّ موجودة؟

**السؤال:** فيه إشعار مؤكد كميته أكبر من رصيد الصنف؟ (قراءة بس — مفيش تنفيذ)

```sql
select count(*) as candidates
  from credit_note_items ci
  join credit_notes  c on c.id = ci.credit_note_id and c.status = 'confirmed'
  join product_stock s on s.product_id = ci.product_id
 where s.quantity < ci.quantity;
```

**بيفتح:** STK-02 · **صفر = الحالة مش موجودة في البيانات، فالبند نظري.** أكبر من صفر = الحالة موجودة ومحتاجة قياس.

---

## Q13 · `product_cost_history` موجود؟

```sql
select to_regclass('public.product_cost_history') as tbl;

select relrowsecurity as rls_enabled
  from pg_class
 where oid = to_regclass('public.product_cost_history');
```

**بيفتح:** بند الـRLS · **`tbl` فاضي = الجدول مش موجود**، والبند مالوش معنى.

---

# إزاي ترجّع النتيجة

لكل استعلام: **الرقم، ووقت التشغيل، وأي `ERROR`**. مش محتاج تفسير — أنا هفسّر.
ولو استعلام رجّع شكل مختلف عن المتوقع (عمود ناقص، جدول مش موجود)، ده نتيجة في حد ذاته: ابعتها زي ما هي.
