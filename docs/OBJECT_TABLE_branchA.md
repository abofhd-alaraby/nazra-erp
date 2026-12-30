# جدول الكائنات — مُولَّد

**مُولَّد بـ`scripts/parity/gen_parity_docs.py` من:** لقطة الشغّالة `scripts/parity/live_catalog.json` (مأخوذة 2026-12-30T10:00:10.420382Z) + كتالوج بناء محلي.
**شجرة الميجريشنات:** `e2d926236edb1fc395d7f3678984d98659095c65` · **ملفات:** 339 · **صفوف `migration_log` في البناء:** 339

| # | النوع | الكائن | تعريف الشغّالة | تعريف البناء | مطابق؟ |
|---|---|---|---|---|---|
| 1 | column | `private.truncate_revoke_before.acl_before` | `text text nullable=YES` | `text text nullable=YES` | أيوه |
| 2 | column | `private.truncate_revoke_before.nspname` | `text text nullable=NO` | `text text nullable=NO` | أيوه |
| 3 | column | `private.truncate_revoke_before.obj_oid` | `oid oid nullable=NO` | `oid oid nullable=NO` | أيوه |
| 4 | column | `private.truncate_revoke_before.relkind` | `"char" char nullable=NO` | `"char" char nullable=NO` | أيوه |
| 5 | constraint | `private.truncate_revoke_before_pkey` | `PRIMARY KEY (obj_oid, role_name)` | `PRIMARY KEY (obj_oid, role_name)` | أيوه |
| 6 | constraint | `public.backup_runs_status_chk` | `CHECK ((status = ANY (ARRAY['running'::text, 'ok'::text, 'failed'::text, 'abandoned'::text])))` | `CHECK ((status = ANY (ARRAY['running'::text, 'ok'::text, 'failed'::text, 'abandoned'::text])))` | أيوه |
| 7 | index | `public.chart_of_accounts.ux_chart_of_accounts_tenant_code` | `CREATE UNIQUE INDEX ux_chart_of_accounts_tenant_code ON public.chart_of_accounts USING btree (COALESCE(tenant_id, '00000000-0000-0000-0000-000000000000'::uuid), code)` | `CREATE UNIQUE INDEX ux_chart_of_accounts_tenant_code ON public.chart_of_accounts USING btree (COALESCE(tenant_id, '00000000-0000-0000-0000-000000000000'::uuid), code)` | أيوه |
| 8 | index | `public.invoices.idx_invoices_warehouse` | `CREATE INDEX idx_invoices_warehouse ON public.invoices USING btree (warehouse_id)` | `CREATE INDEX idx_invoices_warehouse ON public.invoices USING btree (warehouse_id)` | أيوه |
| 9 | rls | `public.money_gate_baseline` | `rls=true` | `rls=true` | أيوه |
| 10 | view option | `public.v_invoice_totals_exceptions` | `security_invoker=true` | `security_invoker=true` | أيوه |

**مطابق: 10 من 10.**
