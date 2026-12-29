import { useSyncExternalStore } from "react";
import { usePermissions } from "@/hooks/usePermissions";
import {
  moneyDeniedSnapshot,
  resolveMoneyAccess,
  subscribeMoneyDenied,
  type MoneyAccess,
} from "@/lib/invoices/moneyAccess";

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
  const {
    canViewField,
    permissionsPending,
    permissionsError,
    hasAuthenticatedUser,
  } = usePermissions();
  // The database refused a money read in this session: it outranks the rows.
  const serverDenied = useSyncExternalStore(
    subscribeMoneyDenied,
    moneyDeniedSnapshot,
    moneyDeniedSnapshot,
  );
  const canSeeInvoiceMoney =
    !serverDenied &&
    canViewField("invoices", "money") &&
    canViewField("invoices", "total_amount") &&
    canViewField("invoices", "paid_amount");
  /**
   * The resolved answer every invoice output must use. While permissions load or
   * a read fails this is `pending`/`error`, and the output refuses either way.
   * A custom role with no row for a field keeps the default (visible), which is
   * the same rule the screens use — an absent row is not a denial.
   */
  const moneyAccess: MoneyAccess = resolveMoneyAccess({
    hasAuthenticatedUser,
    permissionsPending,
    permissionsError,
    canSeeInvoiceMoney,
  });
  return {
    canSeeCustomerMoney: !serverDenied && canViewField("customers", "money"),
    moneyAccess,
    // The invoice screens already carried per-field rows (total_amount, paid_amount),
    // so the answer is the same only when all three agree.
    canSeeInvoiceMoney,
  };
}
