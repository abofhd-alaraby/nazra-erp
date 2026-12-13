import { renderHook } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * The wiring, not the rule: a role whose permissions are already resolved must
 * get an answer immediately (no "still checking" hang), and a failed read must
 * surface as `error` rather than as the default "visible".
 */
const { perms } = vi.hoisted(() => ({
  perms: { pending: false, error: false, canView: true },
}));

vi.mock('@/hooks/usePermissions', () => ({
  usePermissions: () => ({
    canViewField: () => perms.canView,
    permissionsPending: perms.pending,
    permissionsError: perms.error,
  }),
}));

import { useMoneyVisibility } from '@/hooks/useMoneyVisibility';

describe('useMoneyVisibility', () => {
  beforeEach(() => {
    perms.pending = false;
    perms.error = false;
    perms.canView = true;
  });

  it('answers at once for a role with no pending read and the field visible', () => {
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe('allowed');
    expect(result.current.canSeeInvoiceMoney).toBe(true);
  });

  it('answers denied at once for a resolved role without the field', () => {
    perms.canView = false;
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe('denied');
  });

  it('is pending while the permissions are loading', () => {
    perms.pending = true;
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe('pending');
  });

  it('is error when the permission read failed, even though the default would say visible', () => {
    perms.error = true;
    const { result } = renderHook(() => useMoneyVisibility());
    expect(result.current.moneyAccess).toBe('error');
  });
});
