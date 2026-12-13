import { renderHook } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import type { ReactNode } from 'react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * Raw-state tests: nothing is injected as a ready answer. The session state and
 * a permission read that actually throws go through the real `usePermissions`,
 * the real React Query and the real denial chain.
 */
const { auth } = vi.hoisted(() => ({
  auth: { user: null as { id: string } | null, loading: true, fail: false },
}));

vi.mock('@/hooks/useAuth', () => ({
  useAuth: () => ({ user: auth.user, userRole: 'sales', loading: auth.loading }),
}));

vi.mock('@/integrations/supabase/client', () => {
  const rejected = () => Promise.reject(new Error('permission read failed'));
  const chain: Record<string, unknown> = {};
  chain.select = () => chain;
  chain.eq = () => chain;
  chain.maybeSingle = () => (auth.fail ? rejected() : Promise.resolve({ data: null, error: null }));
  chain.single = () => (auth.fail ? rejected() : Promise.resolve({ data: null, error: null }));
  // Lets `await supabase.from(x).select('*').eq(...)` resolve or reject too.
  chain.then = (resolve: (v: unknown) => unknown, reject: (e: unknown) => unknown) =>
    (auth.fail ? rejected() : Promise.resolve({ data: [], error: null })).then(resolve, reject);
  return { supabase: { from: () => chain } };
});

import { useMoneyVisibility } from '@/hooks/useMoneyVisibility';
import { MONEY_ERROR_HINT, MONEY_PENDING_HINT, moneyOutputDenial } from '@/lib/invoices/moneyAccess';

function wrapper({ children }: { children: ReactNode }) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false, gcTime: 0 } } });
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}

describe('money access from raw state', () => {
  beforeEach(() => {
    auth.user = null;
    auth.loading = true;
    auth.fail = false;
  });

  it('an unresolved session is unknown and blocks the output, not the visible default', () => {
    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    expect(result.current.moneyAccess).toBe('pending');
    expect(moneyOutputDenial(result.current.moneyAccess)).toBe(MONEY_PENDING_HINT);
  });

  it('a permission read that actually throws ends as error and blocks the output', async () => {
    auth.user = { id: 'user-1' };
    auth.loading = false;
    auth.fail = true;

    const { result } = renderHook(() => useMoneyVisibility(), { wrapper });
    await vi.waitFor(() => {
      expect(result.current.moneyAccess).toBe('error');
    });
    expect(moneyOutputDenial(result.current.moneyAccess)).toBe(MONEY_ERROR_HINT);
  });
});
