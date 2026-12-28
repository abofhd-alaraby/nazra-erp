/**
 * The one failure of the payment path that is not the user's fault.
 *
 * Recording a payment locks the invoice row and then touches the customer row; deleting an
 * invoice locks the invoice row first and its trigger then updates the customer. The two
 * paths take the same two rows in opposite order, so a rare interleaving deadlocks. Measured
 * on 8 December: 10 race rounds, 2 of them the payment lost with 40P01. Nothing was written
 * in those rounds (the transaction aborts), so the honest answer to the user is "try again",
 * not a raw Postgres error code.
 *
 * The lock order is deliberately NOT changed here: the partner's review called that riskier
 * than the symptom, and this file only turns the code into a sentence.
 */

/** Postgres deadlock_detected. Raised by the server itself, so it arrives as the error code. */
export const DEADLOCK_SQLSTATE = '40P01';
export const DEADLOCK_RETRY = 'DEADLOCK_RETRY';

export function isDeadlock(error: { code?: string | null } | null | undefined): boolean {
  return error?.code === DEADLOCK_SQLSTATE;
}

export function deadlockResponseBody(): { success: false; error: string; code: string } {
  return {
    success: false,
    error: 'حصل تعارض لحظي مع عملية تانية على نفس الفاتورة. مفيش حاجة اتسجلت — جرّب تاني.',
    code: DEADLOCK_RETRY,
  };
}
