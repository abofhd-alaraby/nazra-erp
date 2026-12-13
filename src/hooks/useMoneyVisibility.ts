import { usePermissions } from '@/hooks/usePermissions';

/**
 * Money on the customer and invoice screens, as a field permission.
 *
 * role_field_permissions carries the row (section, field_name = 'money',
 * can_view = false) for the roles that must not see amounts: today أمين المخزن
 * (a storekeeper prepares and hands over documents, he does not price them) and
 * مشاهد (a read-only observer). Admin passes everything, and a role with no row
 * keeps seeing money, so nothing changes for sales or المحاسب.
 *
 * What stays visible when this is false: the customer, the documents, the
 * quantities and the statuses. What goes: balances, credit limit, aging,
 * promises, payment amounts, the statement, list totals and invoice totals.
 */
export function useMoneyVisibility() {
  const { canViewField, permissionsPending } = usePermissions();
  return {
    canSeeCustomerMoney: canViewField('customers', 'money'),
    /**
     * False while the role's field permissions are still loading. Nothing that
     * produces money may run on a guess, so callers must treat this as "not yet".
     */
    moneyKnown: !permissionsPending,
    // The invoice screens already carried per-field rows (total_amount, paid_amount),
    // so the answer is the same only when both agree.
    canSeeInvoiceMoney:
      canViewField('invoices', 'money') &&
      canViewField('invoices', 'total_amount') &&
      canViewField('invoices', 'paid_amount'),
  };
}
