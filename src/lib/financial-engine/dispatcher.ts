/**
 * Dispatcher — bridges declarative posting rules to the atomic DB engine.
 *
 * resolvePostingPayload() — pure helper, fully unit-testable.
 *
 * The client-side RPC wrapper that used to live here (postDocument) is gone: it had no
 * caller in src/ or supabase/functions/, and posting runs either through the edge functions
 * (service role) or through the SECURITY DEFINER functions in the database. Removing it
 * removes the only client call to post_document_atomic; the grant on that function is
 * unchanged and is a separate decision.
 */
import { POSTING_RULES } from './posting.rules';

const round2 = (n: number): number => Math.round(Number(n) * 100) / 100;

export interface PostingDimensions {
  cost_center_id?: string | null;
  project_id?: string | null;
  department_id?: string | null;
}

export interface PostingLinePayload extends PostingDimensions {
  account_code: string;
  side: 'debit' | 'credit';
  amount: number;
  memo?: string;
}

export interface PostingPayload {
  lines: PostingLinePayload[];
  journal_date?: string;
  description?: string;
  tenant_id?: string;
}

export interface ResolvedPosting {
  lines: PostingLinePayload[];
  totalDebit: number;
  totalCredit: number;
  balanced: boolean;
}

/**
 * Pure: builds the rounded, balanced lines for a given event + numeric context.
 * Optional `dimensions` are propagated onto every effective line (Phase 4).
 */
export function resolvePostingPayload(
  event: string,
  ctx: Record<string, number>,
  dimensions?: PostingDimensions,
): ResolvedPosting {
  const rule = POSTING_RULES[event];
  if (!rule) {
    throw new Error(`Unknown posting event: ${event}`);
  }

  const lines: PostingLinePayload[] = rule.lines
    .map((l) => ({
      account_code: l.account_code,
      side: l.side,
      amount: round2(l.amount(ctx) ?? 0),
      memo: l.memo,
      cost_center_id: dimensions?.cost_center_id ?? null,
      project_id: dimensions?.project_id ?? null,
      department_id: dimensions?.department_id ?? null,
    }))
    .filter((l) => l.amount > 0);

  const totalDebit = round2(lines.filter((l) => l.side === 'debit').reduce((s, l) => s + l.amount, 0));
  const totalCredit = round2(lines.filter((l) => l.side === 'credit').reduce((s, l) => s + l.amount, 0));
  const balanced = Math.abs(totalDebit - totalCredit) < 0.01;

  return { lines, totalDebit, totalCredit, balanced };
}
