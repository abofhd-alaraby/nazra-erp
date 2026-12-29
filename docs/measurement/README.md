Measurement scripts (psql, each ends in ROLLBACK, run from the repo root):
- m3.sql   : `-v apply=0|1` guard tests: admin / service_role on posted children, child under another tenant's posted parent
- rb.sql   : service_role writes to posted children (restore-backup context)
- hd2.sql  : sales user saves an invoice with status completed/paid, and a quote with status converted (header-control hole)
- rg.sql   : regression: admin on posted / approved children
- ps.sql   : `-v fix=0|1` cross-tenant read of _parent_doc_status
Set PGPASSWORD from the secret store, never commit it. Test user ids are in docs/handoff-fixer.md.

- customers_safe_view_control.sql : H19-7.7ب — تكلفة تقنيع customers_safe قبل/بعد اللفّ (قراءة فقط).
