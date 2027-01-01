-- 20261204075200_seed_permission_catalog_and_writer_allowlist
-- Reference rows read from the live database: 43 permission_catalog rows and 14 private.writer_allowlist
-- rows. Both are fixed configuration (no tenant or user data). ON CONFLICT DO NOTHING keeps whatever is
-- already there, so on the live database this changes nothing.
-- Dated right after the migration that creates the tables, before the migrations that use them.

insert into public.permission_catalog (key, section, label_ar, group_key, sensitive, enforcement, sort_order) values
  ('accounting.close_period', 'accounting', 'إقفال الفترة', 'extra', false, 'app', 10),
  ('accounting.view_profit_margin', 'accounting', 'هامش الربح', 'sensitive', true, 'app', 20),
  ('customers.export', 'customers', 'التصدير', 'extra', false, 'app', 10),
  ('customers.statement', 'customers', 'كشف الحساب', 'extra', false, 'app', 20),
  ('expenses.approve', 'expenses', 'الاعتماد', 'extra', false, 'app', 10),
  ('inventory.transfer_stock', 'inventory', 'تحويل المخزن', 'extra', false, 'app', 10),
  ('invoices.apply_discount', 'invoices', 'تطبيق خصم', 'sensitive', true, 'trigger', 70),
  ('invoices.approve', 'invoices', 'الاعتماد', 'extra', false, 'app', 110),
  ('invoices.change_price', 'invoices', 'تغيير السعر', 'sensitive', true, 'trigger', 80),
  ('invoices.close_period', 'invoices', 'إقفال الفترة', 'extra', false, 'app', 120),
  ('invoices.delete_line', 'invoices', 'حذف بند', 'delete', false, 'rls', 40),
  ('invoices.edit_after_approval', 'invoices', 'تعديل بعد الطباعة/الاعتماد', 'write', false, 'rls', 30),
  ('invoices.export', 'invoices', 'التصدير', 'extra', false, 'app', 100),
  ('invoices.print', 'invoices', 'الطباعة', 'extra', false, 'app', 90),
  ('invoices.statement', 'invoices', 'كشف الحساب', 'extra', false, 'app', 130),
  ('invoices.transfer_stock', 'invoices', 'تحويل المخزن', 'extra', false, 'app', 140),
  ('invoices.view_cancelled', 'invoices', 'يشوف الملغاة', 'view', false, 'rls', 20),
  ('invoices.view_cost_price', 'invoices', 'سعر التكلفة', 'sensitive', true, 'app', 50),
  ('invoices.view_drafts', 'invoices', 'يشوف المسودات', 'view', false, 'rls', 10),
  ('invoices.view_profit_margin', 'invoices', 'هامش الربح', 'sensitive', true, 'app', 60),
  ('payments.approve', 'payments', 'الاعتماد', 'extra', false, 'app', 10),
  ('products.change_price', 'products', 'تغيير السعر', 'sensitive', true, 'app', 30),
  ('products.view_cost_price', 'products', 'سعر التكلفة', 'sensitive', true, 'app', 10),
  ('products.view_purchase_price', 'products', 'سعر الشراء', 'sensitive', true, 'app', 20),
  ('purchase_orders.approve', 'purchase_orders', 'الاعتماد', 'extra', false, 'app', 40),
  ('purchase_orders.change_price', 'purchase_orders', 'تغيير سعر الشراء', 'sensitive', true, 'app', 30),
  ('purchase_orders.delete_line', 'purchase_orders', 'حذف بند', 'delete', false, 'app', 20),
  ('purchase_orders.print', 'purchase_orders', 'الطباعة', 'extra', false, 'app', 50),
  ('purchase_orders.view_drafts', 'purchase_orders', 'يشوف المسودات', 'view', false, 'app', 10),
  ('quotations.apply_discount', 'quotations', 'تطبيق خصم', 'sensitive', true, 'app', 30),
  ('quotations.approve', 'quotations', 'الاعتماد', 'extra', false, 'app', 60),
  ('quotations.change_price', 'quotations', 'تغيير السعر', 'sensitive', true, 'app', 40),
  ('quotations.delete_line', 'quotations', 'حذف بند', 'delete', false, 'app', 20),
  ('quotations.print', 'quotations', 'الطباعة', 'extra', false, 'app', 50),
  ('quotations.view_drafts', 'quotations', 'يشوف المسودات', 'view', false, 'app', 10),
  ('reports.export', 'reports', 'التصدير', 'extra', false, 'app', 20),
  ('reports.statement', 'reports', 'كشف الحساب', 'extra', false, 'app', 30),
  ('reports.view_profit_margin', 'reports', 'هامش الربح', 'sensitive', true, 'app', 10),
  ('sales_orders.apply_discount', 'sales_orders', 'تطبيق خصم', 'sensitive', true, 'app', 30),
  ('sales_orders.change_price', 'sales_orders', 'تغيير السعر', 'sensitive', true, 'app', 40),
  ('sales_orders.delete_line', 'sales_orders', 'حذف بند', 'delete', false, 'app', 20),
  ('sales_orders.print', 'sales_orders', 'الطباعة', 'extra', false, 'app', 50),
  ('sales_orders.view_drafts', 'sales_orders', 'يشوف المسودات', 'view', false, 'app', 10)
on conflict (key) do nothing;

insert into private.writer_allowlist (fn, note) values
  ('cancel_credit_note', 'credit note cancel'),
  ('cancel_delivery_note', 'cancel with stock reversal'),
  ('cancel_goods_receipt', 'cancel with stock reversal'),
  ('confirm_credit_note', 'credit note confirm'),
  ('convert_invoice_to_delivery', 'creates delivery note from invoice'),
  ('convert_order_to_invoice', 'creates invoice from order'),
  ('convert_quote_to_order', 'creates order from quote, marks quote converted'),
  ('merge_customers_atomic', 'customer merge (admin only, separate fix)'),
  ('post_delivery_note', 'draft/in_transit -> delivered'),
  ('post_document_atomic', 'journal posting, freezes the source document'),
  ('post_goods_receipt', 'draft -> posted'),
  ('post_purchase_invoice', 'posts a purchase invoice and its journal'),
  ('reverse_payment_on_delete', 'payment delete reverses invoice paid_amount/payment_status'),
  ('void_invoice', 'void with reversal journal')
on conflict (fn) do nothing;
