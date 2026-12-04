-- 20261204091000_drop_ambiguous_returnable_overload.sql
-- get_invoice_item_returnable existed twice: (uuid) and (uuid, boolean) where boolean has
-- a default. A one-argument call was therefore ambiguous and raised
-- "function is not unique", so that call style failed for every caller.
-- The single-argument version is dropped; (uuid, boolean) keeps its default, so a
-- one-argument call now resolves to it and two-argument callers are untouched.
-- Approved by Mohamed. No other function, policy or trigger depends on the dropped
-- signature (checked in pg_depend). A public-schema backup was taken before this batch.
drop function if exists public.get_invoice_item_returnable(uuid);
