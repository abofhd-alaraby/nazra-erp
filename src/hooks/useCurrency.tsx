import { createContext, useContext, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { useAuth } from "@/hooks/useAuth";
import { settingsRepository } from "@/lib/repositories/settingsRepository";
import {
  currencySymbol,
  displayCurrency,
  formatCompactMoney,
  formatMoney,
  formatTableAmount,
  setDisplayCurrency,
} from "@/lib/format";

const FALLBACK = "EGP";

/**
 * Reads `company_settings.currency` once per signed-in user and hands it to the
 * formatting module, so every `formatMoney(value)` in the app renders the
 * company's currency. No component takes a currency prop.
 *
 * A missing setting, a failed read or an unknown code all fall back to EGP: a
 * document must print even when the setting cannot be read, so this never
 * throws and never leaves the display blank.
 */
async function readCurrency(): Promise<string> {
  try {
    const row = await settingsRepository.getCompany();
    return row?.currency?.trim() || FALLBACK;
  } catch {
    return FALLBACK;
  }
}

interface CurrencyContextValue {
  /** ISO code in effect for display, e.g. "EGP". */
  currency: string;
  /** Display symbol, e.g. "ج.م". */
  symbol: string;
  money: (
    value: number | string | null | undefined,
    opts?: { withSuffix?: boolean },
  ) => string;
  tableAmount: (
    value: number | string | null | undefined,
    opts?: { withSuffix?: boolean },
  ) => string;
  compact: (value: number | string | null | undefined) => string;
}

const CurrencyContext = createContext<CurrencyContextValue | null>(null);

export function CurrencyProvider({ children }: { children: ReactNode }) {
  const { user } = useAuth();
  const { data } = useQuery({
    queryKey: ["company-currency", user?.id ?? "anon"],
    queryFn: readCurrency,
    enabled: !!user,
    retry: false,
    staleTime: 5 * 60_000,
    refetchOnWindowFocus: false,
  });

  const currency = data ?? FALLBACK;
  if (displayCurrency() !== currency) setDisplayCurrency(currency);

  const value: CurrencyContextValue = {
    currency,
    symbol: currencySymbol(currency),
    money: (v, opts) => formatMoney(v, { ...opts, currency }),
    tableAmount: (v, opts) => formatTableAmount(v, { ...opts, currency }),
    compact: (v) => formatCompactMoney(v, { currency }),
  };

  return (
    <CurrencyContext.Provider value={value}>
      {children}
    </CurrencyContext.Provider>
  );
}

/** Explicit access for a component that needs the code or symbol itself. */
export function useCurrency(): CurrencyContextValue {
  const ctx = useContext(CurrencyContext);
  if (ctx) return ctx;
  // Outside the provider (tests, print views rendered standalone): EGP, no throw.
  const currency = displayCurrency();
  return {
    currency,
    symbol: currencySymbol(currency),
    money: (v, opts) => formatMoney(v, { ...opts, currency }),
    tableAmount: (v, opts) => formatTableAmount(v, { ...opts, currency }),
    compact: (v) => formatCompactMoney(v, { currency }),
  };
}
