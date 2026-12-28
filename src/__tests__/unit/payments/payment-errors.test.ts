import { describe, expect, it } from 'vitest';
import {
  DEADLOCK_RETRY,
  DEADLOCK_SQLSTATE,
  deadlockResponseBody,
  isDeadlock,
} from '../../../../supabase/functions/_shared/paymentErrors';

// 40P01 is the only payment failure that is not the request's fault. The point of these
// tests is that the mapping stays narrow: a deadlock becomes "try again", nothing else does.

describe('isDeadlock', () => {
  it('is true for the Postgres deadlock code', () => {
    expect(isDeadlock({ code: DEADLOCK_SQLSTATE })).toBe(true);
  });

  it('is false for every other Postgres error code', () => {
    for (const code of ['23505', '42501', 'P0001', '22P02', '40001', '', '40P01 ']) {
      expect(isDeadlock({ code })).toBe(false);
    }
  });

  it('is false when there is no error at all', () => {
    expect(isDeadlock(null)).toBe(false);
    expect(isDeadlock(undefined)).toBe(false);
    expect(isDeadlock({})).toBe(false);
    expect(isDeadlock({ code: null })).toBe(false);
  });
});

describe('deadlockResponseBody', () => {
  it('is a clean refusal with its own code, not a Postgres message', () => {
    const body = deadlockResponseBody();
    expect(body.success).toBe(false);
    expect(body.code).toBe(DEADLOCK_RETRY);
    expect(body.error).toContain('جرّب تاني');
    expect(body.error).not.toContain(DEADLOCK_SQLSTATE);
  });
});
