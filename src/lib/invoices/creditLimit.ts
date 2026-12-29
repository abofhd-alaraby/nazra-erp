/**
 * Credit-limit decision for the invoice screen (v5 item 9).
 *
 * The mockup has three states on the customer card:
 *   ok    - inside the limit
 *   warn  - over the limit, but the invoice is paid cash/bank/advance: warn only
 *   block - over the limit and the invoice is credit or installment: issuing is blocked
 *           and a reason (or an approval number) is required.
 *
 * `used` is what the customer already owes; only credit and installment add the new
 * invoice amount to it. A null or zero limit means "no limit set", not "zero allowed".
 */
export type CreditPaymentMethod =
  "cash" | "bank" | "credit" | "advance" | "installment";
export type CreditState = "ok" | "warn" | "block";

export interface CreditLimitInput {
  creditLimit: number | null | undefined;
  used: number | null | undefined;
  newAmount?: number | null;
  paymentMethod: string | null | undefined;
}

export interface CreditLimitResult {
  state: CreditState;
  blocked: boolean;
  requiresReason: boolean;
  limit: number | null;
  used: number;
  projected: number;
  excess: number;
  /** projected ÷ limit as a whole percent, or null when there is no limit */
  percent: number | null;
}

const ADDS_TO_DEBT = new Set<string>(["credit", "installment"]);

export function evaluateCreditLimit(
  input: CreditLimitInput,
): CreditLimitResult {
  const limit =
    input.creditLimit == null || input.creditLimit <= 0
      ? null
      : Number(input.creditLimit);
  const used = Number(input.used ?? 0);
  const method = (input.paymentMethod ?? "").toLowerCase();
  const addsToDebt = ADDS_TO_DEBT.has(method);
  const projected = used + (addsToDebt ? Number(input.newAmount ?? 0) : 0);

  if (limit == null) {
    return {
      state: "ok",
      blocked: false,
      requiresReason: false,
      limit: null,
      used,
      projected,
      excess: 0,
      percent: null,
    };
  }

  const over = projected > limit;
  const state: CreditState = !over ? "ok" : addsToDebt ? "block" : "warn";

  return {
    state,
    blocked: state === "block",
    requiresReason: state === "block",
    limit,
    used,
    projected,
    excess: Math.max(0, Math.round((projected - limit) * 100) / 100),
    percent: Math.round((projected / limit) * 100),
  };
}
