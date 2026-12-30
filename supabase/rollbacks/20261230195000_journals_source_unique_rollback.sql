-- rollback لـ20261230195000_journals_source_unique.sql
-- مفيش begin ولا commit: الرانر بيملك المعاملة.
drop index if exists public.ux_journals_source;
