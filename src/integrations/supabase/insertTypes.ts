import type { Database } from './types';

/**
 * Columns that are NOT NULL in the database but are filled server-side by BEFORE INSERT
 * triggers, so application code never supplies them:
 *   tenant_id        -> set_tenant_id_default
 *   invoice_number   -> zz_doc_number_invoices
 *   quotation_number -> zz_doc_number_quotations
 *   order_number     -> zz_doc_number_sales_orders
 *   payment_number   -> trg_generate_payment_number
 *
 * The generated `Insert` types still mark them required. This mapping widens exactly those
 * columns to optional at the repository boundary. Type only: no runtime behaviour changes.
 */
type TriggerFilled =
  | 'tenant_id'
  | 'invoice_number'
  | 'quotation_number'
  | 'order_number'
  | 'payment_number';

export type InsertOf<T> = Omit<T, TriggerFilled> &
  Partial<Pick<T, Extract<keyof T, TriggerFilled>>>;

export type TablesInsert<K extends keyof Database['public']['Tables']> = InsertOf<
  Database['public']['Tables'][K]['Insert']
>;
