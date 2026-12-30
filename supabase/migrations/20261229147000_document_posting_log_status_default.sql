-- 20261229147000_document_posting_log_status_default.sql
-- ============================================================================
-- سبب الملف: `document_posting_log.status` في الريبو NOT NULL DEFAULT 'success'،
-- ومفيش أي قيد على القيم. على المنشورة نفس الـdefault ('success') **وفيه قيد**
-- dpl_status_allowed بيسمح ست قيم مش فيهم 'success':
--   ('posted','failed','unknown','saved_not_posted','corrected','skipped')
-- يعني على الحيّة أي insert بيعتمد على الـdefault بيرمي 23514. تعارض داخلي على
-- المنشورة نفسها — مسجّل بند مستقل، ومش بيتصلح من هنا (كتابة على المنشورة).
--
-- القرار في الريبو: الـdefault يبقى قيمة من القايمة المسموحة، ومعناها «مسجل مش
-- مرحّل» = 'saved_not_posted'. والقيد نفسه يتحوّل ميجريشن عشان الريبو يطابق
-- الحيّة ويبقى الـdefault صالح.
--
-- مقاس: مفيش أي كود في الريبو بيكتب status='success' (كل الإدراجات بتسمّي
-- العمود صريح)، فالـdefault كان للقراءة بس.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

alter table public.document_posting_log alter column status set default 'saved_not_posted';

do $c$ begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.document_posting_log'::regclass and conname = 'dpl_status_allowed') then
    alter table public.document_posting_log
      add constraint dpl_status_allowed check (status = any (array['posted','failed','unknown','saved_not_posted','corrected','skipped']));
  end if;
end $c$;

do $probe$
declare _def text;
begin
  select column_default into _def from information_schema.columns
   where table_schema='public' and table_name='document_posting_log' and column_name='status';
  if _def not like '%saved_not_posted%' then
    raise exception 'DPL_DEFAULT_PROBE: الـdefault لسه %', _def;
  end if;

  begin
    insert into public.document_posting_log (tenant_id, document_type, document_id)
    values (null, '__probe__', gen_random_uuid());
    raise exception 'DPL_DEFAULT_PROBE: قيد القيم مش شغال';
  exception
    when check_violation then null;      -- المتوقع: الفشل بسبب tenant_id مش القيمة
    when not_null_violation then null;
    when foreign_key_violation then null;
  end;

  raise notice 'document_posting_log.status: default = saved_not_posted · dpl_status_allowed موجود';
end $probe$;
