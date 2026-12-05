-- Rollback for 20261205000600_document_numbering_counters.sql
--
-- Drops only what that migration created. It does not touch any document row:
-- the counters table is bookkeeping, and no document number was derived from it
-- yet (the 14 generators are switched over in a later change).

begin;

drop function if exists public.next_doc_number(uuid, text, integer, integer);
drop table if exists public.document_counters;

commit;
