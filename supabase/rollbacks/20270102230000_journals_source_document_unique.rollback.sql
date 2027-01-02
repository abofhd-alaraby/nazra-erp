-- تراجع حزمة 20270102230000.
-- الحزمة عملت تلات حاجات: ألزمت source_type، أنشأت فهرست فريد، وشالت فهرست غير فريد مكرّر.
-- التراجع بيعكس التلاتة. مفيش صف اتمسح ومفيش رقم اتغيّر، فمفيش داتا ترجع.

-- 1. الفهرست غير الفريد اللي الحزمة شالته — يرجع بنفس التعريف.
create index if not exists idx_journals_source on public.journals (source_type, source_id);

-- 2. الفهرست الفريد اللي الحزمة أنشأته.
drop index if exists public.ux_journals_source_document;

-- 3. إلزام source_type — يرجع nullable زي ما كان.
alter table public.journals alter column source_type drop not null;

-- ux_journals_expense_source ما اتلمسش في الحزمة، فمش محتاج تراجع.
