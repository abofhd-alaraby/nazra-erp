-- 20261230101000_repo_missing_constraints_indexes
-- قيود وفهارس موجودة على الشغّالة ومش موجودة في الريبو.
-- مأخوذة حرفيًا من كتالوج الشغّالة:
--   chart_of_accounts_code_key = UNIQUE (tenant_id, code)  على public.chart_of_accounts
--   idx_invoices_warehouse     = btree (warehouse_id)      على public.invoices
--
-- custom_roles_name_key = UNIQUE (name) **مش في الملف ده**: البناء فيه 6 أسماء
-- أدوار مكررة (الدور نفسه على أكتر من شركة)، والقيد هيفشل. مستني قرار.
-- (الملف قابل للزيادة بالقيد بعد القرار.)

-- ⚠️ ٣٠ ديسمبر — شيلنا من الملف ده القيد chart_of_accounts_code_key:
--    اتقاس من كتالوج الشغّالة (استعلام pg_constraint على public.chart_of_accounts)
--    وطلع **مش موجود** عليها. اللي موجود عليها فهرس فريد دالّي:
--      ux_chart_of_accounts_tenant_code = UNIQUE (COALESCE(tenant_id,'0000…'::uuid), code)
--    والقيد القديم كان متسجّل من كتالوج مأخوذ قبل ٠٠:٠٧Z. تسجيله كان هيضيف كائن
--    الشغّالة ماعندهاش، وأضعف منه (NULL في unique عادي مش بيتكرر).
--    مفيش أي حاجة اتحطت بدله: ux_chart_of_accounts_tenant_code موجود في الريبو أصلاً.

-- 2) فهرس على مخزن الفاتورة
create index if not exists idx_invoices_warehouse
  on public.invoices using btree (warehouse_id);
