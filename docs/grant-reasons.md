# GRANT EXECUTE reasons

A `GRANT EXECUTE` on a function is a decision, and the reason belongs next to
the decision — but **a migration that has already been applied is never
edited**. Its sha256 is its identity in `migration_log`: change one comment and
the old row points at a file that no longer exists, and "did this file run?"
stops having an answer.

So reasons live here. The gate (`scripts/fitness/check-grant-reasons.mjs`)
accepts a reason from either place:

- a comment directly above the `GRANT` in the same file, or
- a row in the table below, keyed by migration file + function.

A grant with no reason in either place fails.

| migration | function | role(s) | why it is safe |
|---|---|---|---|
| `20260424172824_a22c14e6-c313-41b7-9394-79e8c4ade57a.sql` | `admin_requeue_event(uuid)` | authenticated | `SECURITY DEFINER` + `search_path=public`; refuses when `auth.uid()` is null, and again unless `has_role(auth.uid(),'admin')`. |
| `20260508113658_76866206-5b08-42a7-9107-d428ace75762.sql` | `validate_ledger_integrity(uuid)` | authenticated | `SECURITY DEFINER`; takes the tenant from `get_current_tenant()` when a user is present and ignores the argument; `STABLE`, reads only. |
| `20260508113658_76866206-5b08-42a7-9107-d428ace75762.sql` | `create_journal_reversal(uuid,text,date)` | authenticated | `SECURITY DEFINER`; raises when `get_current_tenant()` is null, requires a written reversal reason, and only reverses an entry that is already posted. |
| `20260513235750_3b1b20d3-067a-4e53-b2a9-efd5fe355177.sql` | `get_low_stock_products()` | authenticated | `SECURITY DEFINER`; the query is filtered by `tenant_id = get_current_tenant()`. |
| `20260513235750_3b1b20d3-067a-4e53-b2a9-efd5fe355177.sql` | `get_unpaid_invoices_summary()` | authenticated | `SECURITY DEFINER`; money permission gate raises `42501` before delegating to `_money_impl_get_unpaid_invoices_summary`. |
| `20260513235750_3b1b20d3-067a-4e53-b2a9-efd5fe355177.sql` | `get_monthly_sales_decline()` | authenticated | `SECURITY DEFINER`; money permission gate raises `42501` before delegating to `_money_impl_get_monthly_sales_decline`. |
| `20260514055255_b0e50809-0998-4eba-b1d2-af73ca95a8bc.sql` | `get_dashboard_overview()` | authenticated | `SECURITY DEFINER`; `v_tenant := get_user_tenant_id(auth.uid())`, raises when null, every query filtered by that tenant. |
| `20260516214342_d7655bd6-d5d4-42e6-93ea-ecba505d2881.sql` | `get_user_tenant_id(uuid)` | authenticated, anon, service_role | `SECURITY DEFINER`; returns the caller's own tenant only (`_user_id = auth.uid()`), or when there is no signed-in user. |
| `20260526062031_45eb041c-f90e-4dd4-a9a4-98c7213c953c.sql` | `save_quotation_with_items(uuid,jsonb,jsonb)` | authenticated | `SECURITY DEFINER`; `get_current_tenant()` is mandatory and `check_section_permission(auth.uid(),'sales_orders',…)` is checked before writing. |
| `20260526084059_cbcf5841-558c-4d0b-9990-9dac889f7b6a.sql` | `log_posting_failure(uuid,text,uuid,text,text)` | service_role | Revoked from `PUBLIC`, `anon` and `authenticated`; only the service role can write the failure row into `document_posting_log`. |
| `20260526084059_cbcf5841-558c-4d0b-9990-9dac889f7b6a.sql` | `post_document_atomic(text,text,uuid,jsonb)` | authenticated, service_role | `SECURITY DEFINER`; a signed-in caller can only post into their own company, the `tenant_id` in the context is honoured only for service-role edge functions. |

**Rule for new grants:** a new `GRANT EXECUTE` needs a reason — an inline comment
above it, or a row here — in the same change. The gate enforces it.
