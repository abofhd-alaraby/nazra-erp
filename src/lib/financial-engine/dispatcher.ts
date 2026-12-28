/**
 * Dispatcher — bridges declarative posting rules to the atomic DB engine.
 *
 * resolvePostingPayload() — pure helper, fully unit-testable.
 * postDocument()           — runtime wrapper that calls `post_document_atomic` RPC.
 */
import { supabase } from '@/integrations/supabase/client';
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

/** Invokes the atomic posting RPC. Returns the journal id (or existing id on idempotent re-call). */
export async function postDocument(
  event: string,
  sourceType: string,
  sourceId: string,
  ctx: Record<string, number>,
  extra?: {
    journal_date?: string;
    description?: string;
    tenant_id?: string;
    dimensions?: PostingDimensions;
  },
): Promise<string> {
  const resolved = resolvePostingPayload(event, ctx, extra?.dimensions);
  if (!resolved.balanced) {
    throw new Error(`Posting payload is unbalanced for ${event}: debit=${resolved.totalDebit} credit=${resolved.totalCredit}`);
  }
  if (resolved.lines.length < 2) {
    throw new Error(`Posting payload has fewer than 2 effective lines for ${event}`);
  }

  const payload: PostingPayload = {
    lines: resolved.lines,
    journal_date: extra?.journal_date,
    description: extra?.description ?? POSTING_RULES[event].description,
    tenant_id: extra?.tenant_id,
  };

  const { data, error } = await supabase.rpc('post_document_atomic', {
    p_event: event,
    p_source_type: sourceType,
    p_source_id: sourceId,
    p_context: payload as never,
  });

  if (error) {
    // سجل الفشل لازم يعيش بعد الرفع: الكتابة جوّه الدالة بتترجّع مع الجملة الفاشلة،
    // فبنسجّله هنا في نداء منفصل قبل ما نرفع الخطأ.
    // الحالة بتتحدد بالدليل: خطأ رجع من القاعدة (بـSQLSTATE) = فشل مؤكد.
    // خطأ بلا SQLSTATE (شبكة/مهلة/انقطاع) = مجهول — إحنا مش عارفين، ومش هنكتب «فشل».
    const POSTING_LOG_TIMEOUT_MS = 2000; // جزء من العقد: المتصل بيسيب الانتظار بعده
    const definite = typeof (error as { code?: string }).code === 'string' && (error as { code?: string }).code !== '';
    try {
      const deadline = new Date(Date.now() + POSTING_LOG_TIMEOUT_MS).toISOString();
      // logCall ما بيرفضش أبدًا: الفشل بيتحوّل لنتيجة، فلو المهلة كسبت السباق
      // مايفضلش وعد مرفوض شغال في الخلفية يطلع كخطأ غير معالَج بعد ما الأصل اترفع.
      const logCall = Promise.resolve(
        supabase.rpc('nz_log_posting_failure', {
          p_source_type: sourceType,
          p_source_id: sourceId,
          p_event: event,
          p_reason: error.message ?? String(error),
          p_status: definite ? 'failed' : 'unknown',
          p_sqlstate: definite ? (error as { code?: string }).code : null,
          p_tenant_id: payload.tenant_id ?? null,
          p_deadline: deadline,
        }),
      ).then(
        (res) => res as { error?: { message?: string; code?: string } | null },
        (rejection) => ({ error: { message: String(rejection) } }),
      );
      const timeout = new Promise<never>((_, reject) =>
        setTimeout(() => reject(new Error('nz_log_posting_failure timeout')), POSTING_LOG_TIMEOUT_MS));
      const logged = await Promise.race([logCall, timeout]);
      if (logged.error) {
        // رصد مستقل لفشل التسجيل نفسه — منفصل عن رصد فشل الترحيل.
        console.error('[financial-engine][log-failure] posting-failure log rejected by DB:', logged.error.message ?? logged.error.code);
      }
    } catch (logErr) {
      // مهلة التسجيل مش دليل إن السطر مش هيتكتب: الطلب بيفضل شغال وممكن يوصل متأخر
      // ويتسجّل بـ[late]. فبنقول «مش عارفين»، مش «فشل التسجيل».
      console.error('[financial-engine][log-failure] posting-failure log still pending after timeout; it may land late:', logErr);
    }
    throw error;
  }
  return data as unknown as string;
}

