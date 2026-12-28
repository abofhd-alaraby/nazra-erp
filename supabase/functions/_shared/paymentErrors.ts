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
 *
 * Why "nothing was recorded" is a fact and not a hope: the payment path's writes all happen
 * inside one call, public.create_payment_posted, and PostgREST runs that call in a single
 * transaction (payment row, invoice paid_amount/payment_status, journal entry). 40P01 aborts
 * that transaction, so none of the three is written. Two things sit outside it, and neither
 * contradicts the sentence: the idempotency reservation (operation_idempotency, one row, a
 * bookkeeping key rather than a payment) and the reads before the call. A retry with the SAME
 * idempotency key is refused as a replay, which is why the app sends a fresh key per attempt;
 * an automatic retry with a reused key would be the one case where "try again" misleads.
 *
 * Not counted as a failure either: the denial hook records 42501, 23514 and P0001 only, so a
 * deadlock never lands in the refusal log as a refused payment.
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

/**
 * What the screen says the second time in a row. Twice is a pattern, not bad luck: the third
 * "try again" teaches the user that the message means nothing, so it stops being advice and
 * becomes a report.
 */
export const DEADLOCK_REPEAT_MESSAGE =
  'التعارض اتكرر مرتين ورا بعض على نفس الفاتورة. مفيش حاجة اتسجلت، بس متكررش المحاولة — بلّغ الدعم وابعت وقت المحاولة.';

/** Two refusals in a row is the point where the advice changes. */
export const DEADLOCK_REPEAT_THRESHOLD = 2;
