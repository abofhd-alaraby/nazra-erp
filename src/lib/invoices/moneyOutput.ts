/**
 * One gate for every invoice output that carries money.
 *
 * The rule the review settled on: a role that may not see invoice amounts must
 * not be able to obtain them from any produced file, and nothing may be
 * produced while the answer is still unknown. So each output path asks this
 * before it builds, instead of relying on whether a button was rendered.
 */
export const MONEY_PERMISSION_HINT = 'مش من حقك تشوف مبالغ الفواتير';
export const MONEY_PENDING_HINT = 'بيتم التحقق من صلاحياتك، جرّب بعد لحظة';

export interface MoneyOutputState {
  canSeeInvoiceMoney: boolean;
  /** False while the role's field permissions are still loading. */
  moneyKnown: boolean;
}

/** `null` when the output may be produced, otherwise the reason to show. */
export function moneyOutputDenial(state: MoneyOutputState): string | null {
  if (!state.moneyKnown) return MONEY_PENDING_HINT;
  if (!state.canSeeInvoiceMoney) return MONEY_PERMISSION_HINT;
  return null;
}
