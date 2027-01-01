/**
 * Who may produce an invoice output that carries money.
 *
 * Three answers, and each one has a behaviour:
 *
 * - `pending`  — the role's field permissions are still being read. Refuse.
 * - `error`    — the read failed or the answer is not certain. Refuse.
 * - `allowed`  — a resolved role whose rule permits amounts. Produce.
 * - `denied`   — a resolved role whose rule forbids amounts. Refuse.
 *
 * The resolution itself is pure so it can be tested without a browser, and the
 * grant it returns is the only way into the low-level PDF writers: a new output
 * path cannot skip the gate without failing to compile.
 */
export const MONEY_PERMISSION_HINT = "مش من حقك تشوف مبالغ الفواتير";
export const MONEY_PENDING_HINT = "بيتم التحقق من صلاحياتك، جرّب بعد لحظة";
export const MONEY_ERROR_HINT =
  "تعذر التحقق من صلاحياتك، حدّث الصفحة وحاول تاني";

export type MoneyAccess = "pending" | "error" | "allowed" | "denied";

export interface MoneyAccessInput {
  /** False once the session bootstrap finished without a signed-in user. */
  hasAuthenticatedUser: boolean;
  /** Field permissions are still loading. */
  permissionsPending: boolean;
  /** A field-permission read failed, so the answer is not trustworthy. */
  permissionsError: boolean;
  /** What the resolved rows say (only meaningful once nothing is pending). */
  canSeeInvoiceMoney: boolean;
}

export function resolveMoneyAccess(input: MoneyAccessInput): MoneyAccess {
  // Still checking is "wait", not "no".
  if (input.permissionsPending) return "pending";
  // The session finished without a signed-in user: nobody may produce a priced
  // file, whatever the permission defaults would say for an anonymous visitor.
  if (!input.hasAuthenticatedUser) return "error";
  if (input.permissionsError) return "error";
  return input.canSeeInvoiceMoney ? "allowed" : "denied";
}

/** The reason to show, or `null` when the output may be produced. */
export function moneyOutputDenial(access: MoneyAccess): string | null {
  switch (access) {
    case "allowed":
      return null;
    case "pending":
      return MONEY_PENDING_HINT;
    case "error":
      return MONEY_ERROR_HINT;
    case "denied":
      return MONEY_PERMISSION_HINT;
  }
}

/** Proof that the gate ran and said yes. Cannot be constructed any other way. */
export interface MoneyGrant {
  readonly access: "allowed";
}

export class MoneyOutputBlocked extends Error {
  constructor(readonly reason: string) {
    super(reason);
    this.name = "MoneyOutputBlocked";
  }
}

/**
 * Turn an access answer into a grant, or throw. The low-level writers require a
 * grant, so every path that writes a priced file has to ask this first.
 */
export function requireMoneyGrant(access: MoneyAccess): MoneyGrant {
  if (access !== "allowed")
    throw new MoneyOutputBlocked(
      moneyOutputDenial(access) ?? MONEY_PERMISSION_HINT,
    );
  return { access: "allowed" };
}

/**
 * Run a produce step only with a grant. The produce function cannot reach the
 * writers without one, so a caller that skips the resolver does not compile.
 */
export function runMoneyOutput<T>(
  access: MoneyAccess,
  produce: (grant: MoneyGrant) => T,
): T {
  return produce(requireMoneyGrant(access));
}

/**
 * The server refusing to hand over invoice money.
 *
 * The gate in the database raises SQLSTATE 42501 with MONEY_PERMISSION_HINT as
 * its message, so the hint is the reliable marker: 42501 alone is also raised by
 * ordinary row-level-security denials, and those must keep surfacing as errors.
 */
export function isMoneyDeniedError(error: unknown): boolean {
  if (!error) return false;
  const e = error as { message?: string; details?: string; hint?: string };
  const text = [e.message, e.details, e.hint].filter(Boolean).join(" ");
  return text.includes(MONEY_PERMISSION_HINT);
}

/**
 * Set the first time any money read comes back refused.
 *
 * The field-permission rows say what a role may see, but the database is the
 * authority: once it refuses, every money surface in the session hides its
 * numbers instead of painting zeros.
 */
let moneyDenied = false;
const deniedListeners = new Set<() => void>();

export function markMoneyDenied(): void {
  if (moneyDenied) return;
  moneyDenied = true;
  deniedListeners.forEach((listener) => listener());
}

export function moneyDeniedSnapshot(): boolean {
  return moneyDenied;
}

export function subscribeMoneyDenied(listener: () => void): () => void {
  deniedListeners.add(listener);
  return () => {
    deniedListeners.delete(listener);
  };
}
