-- 20261230195000_journals_source_unique.sql
--
-- من فحص 2026-12-30 (SEC-19): مفيش قيد فريد على مصدر القيد، فاسترجاع دفعة
-- بيرحّل قيد تاني لنفسها. الفهرس ده بيمنع أي قيدين لنفس (source_type, source_id).
--
-- الجرد قبل البناء: صفر مصدر مكرر (قراءة على المنشورة وعلى نسخة البناء).
-- وكل مسارات العكس في القاعدة بتكتب source_type مختلف عن الأصل:
--   create_journal_reversal          → 'reversal'             و source_id = معرّف القيد الأصلي
--   reverse_journal_for_credit_note  → 'credit_note_reversal' و source_id = معرّف المرتجع
-- فالفهرس مش بيكسر أي عكس.
--
-- القيود اللي source_id فيها NULL مسموحة ومش بتتعارض (NULLs distinct في Postgres)،
-- فمفيش داعي لشرط جزئي.
--
-- مفيش begin ولا commit: الرانر بيملك المعاملة.

create unique index if not exists ux_journals_source
  on public.journals (source_type, source_id);
