-- 20261229020000_document_posting_log_client_write_rollback.sql
-- ============================================================================
-- تراجع عن 20261229020000_document_posting_log_client_write.sql.
--
-- **الرجوع بيرجّع السياسات. الصلاحيات متلمستش — الحزمة مسحتش صلاحية كانت
-- موجودة: `authenticated` كان معاه `SELECT` قبلها وبعدها.**
--
-- وده مقصود: `grant insert, update, delete` هنا كان هيخلق صلاحية مكانتش
-- موجودة على المنشورة ولا يوم — يعني تطبيق + تراجع = العميل يقدر يكتب في سجل
-- الترحيل. التراجع مايخلقش صلاحية: لو الحزمة مسحتش حاجة، التراجع مايديش حاجة.
--
-- ومش بيمسح أي صف ومش بيلمس RLS (كانت مفعّلة قبل الحزمة).
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop policy if exists dpl_no_client_insert on public.document_posting_log;
drop policy if exists dpl_no_client_update on public.document_posting_log;
drop policy if exists dpl_no_client_delete on public.document_posting_log;
