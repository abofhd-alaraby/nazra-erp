import { describe, expect, it } from 'vitest';
import {
  applyRowCaps,
  BODY_TOO_LARGE_HELP,
  countRequestedRows,
  DEFAULT_TABLE_ROW_LIMIT,
  MAX_BODY_BYTES,
  MAX_TOTAL_ROWS,
  readJsonCapped,
  ROW_LIMIT_HELP,
} from '../../../supabase/functions/_shared/restoreLimits';

// readJsonCapped بيستخدم `req.headers` و`req.body` وبس، فالستَب ده كافي لمسار
// الـContent-Length من غير ما نبني جسم 8 ميجا حقيقي.
function stubRequest(headers: Record<string, string>, body: unknown = null): Request {
  return { headers: new Headers(headers), body } as unknown as Request;
}

function jsonRequest(payload: string): Request {
  return new Request('http://127.0.0.1/restore-backup', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: payload,
  });
}

// جسم chunked: مفيش Content-Length، فالعدّاد هو اللي لازم يوقف الطلب.
function streamRequest(bytes: number): Request {
  const chunk = new Uint8Array(1024 * 1024);
  let sent = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      if (sent >= bytes) {
        controller.close();
        return;
      }
      controller.enqueue(chunk);
      sent += chunk.byteLength;
    },
  });
  return new Request('http://127.0.0.1/restore-backup', {
    method: 'POST',
    body: stream,
    duplex: 'half',
  } as RequestInit);
}

describe('restore body size cap', () => {
  it('يرفض جسم أكبر من 8 MB من Content-Length قبل ما يقرا بايت', async () => {
    const result = await readJsonCapped(stubRequest({ 'content-length': String(MAX_BODY_BYTES + 1) }));
    expect(result).toEqual({ ok: false, reason: 'too_large', observed: MAX_BODY_BYTES + 1 });
  });

  it('الحد عند السقف بالظبط مش تجاوز: 8 MB بيعدّي للقراءة', async () => {
    const result = await readJsonCapped(stubRequest({ 'content-length': String(MAX_BODY_BYTES) }));
    // مفيش جسم، فالفشل من نوع bad_json مش too_large — يعني السقف ما اتحركش
    expect(result).toEqual({ ok: false, reason: 'bad_json' });
  });

  it('يرفض جسم chunked أكبر من 8 MB من غير Content-Length', async () => {
    const result = await readJsonCapped(streamRequest(MAX_BODY_BYTES + 1));
    expect(result.ok).toBe(false);
    if (!result.ok) {
      expect(result.reason).toBe('too_large');
      if (result.reason === 'too_large') expect(result.observed).toBeGreaterThan(MAX_BODY_BYTES);
    }
  });

  it('سقف الجسم مثبّت على 8 ميجا بالرقم، مش بالنسبة لنفسه', () => {
    // بدون السطر ده الاختبارات بتقارن السقف بنفسه: رفعه لـ64 ميجا بيسيبها كلها خضرا.
    expect(MAX_BODY_BYTES).toBe(8 * 1024 * 1024);
  });

  it('بيقبل جسم تحت السقف ويفكّه، وبيرفض JSON بايظ', async () => {
    expect(await readJsonCapped(jsonRequest('{"tables":["customers"]}'))).toEqual({
      ok: true,
      value: { tables: ['customers'] },
    });
    expect(await readJsonCapped(jsonRequest('not json'))).toEqual({ ok: false, reason: 'bad_json' });
  });
});

describe('restore row caps', () => {
  it('سقف الصفوف الإجمالي مثبّت على 50000 بالرقم', () => {
    expect(MAX_TOTAL_ROWS).toBe(50_000);
  });


  const rows = (n: number) => Array.from({ length: n }, (_, i) => ({ id: i }));

  it('سقف الصفوف الإجمالي 50000: 50001 يترفض و50000 بيعدّي', () => {
    const over = countRequestedRows({ customers: rows(30_000), products: rows(20_001) }, ['customers', 'products']);
    const at = countRequestedRows({ customers: rows(30_000), products: rows(20_000) }, ['customers', 'products']);
    expect(over).toBe(50_001);
    expect(over > MAX_TOTAL_ROWS).toBe(true);
    expect(at).toBe(50_000);
    expect(at > MAX_TOTAL_ROWS).toBe(false);
  });

  it('بيعدّ الجداول المطلوبة بس، مش كل اللي في الجسم', () => {
    expect(countRequestedRows({ customers: rows(3), products: rows(1000) }, ['customers'])).toBe(3);
  });

  it('السقف الافتراضي 20000 بيقطع ويقول إن القطع افتراضي', () => {
    const result = applyRowCaps(rows(25_000));
    expect(DEFAULT_TABLE_ROW_LIMIT).toBe(20_000);
    expect(result.rows).toHaveLength(20_000);
    expect(result.truncated).toBe(5_000);
    expect(result.truncatedByDefault).toBe(true);
  });

  it('عند السقف الافتراضي بالظبط مفيش قطع ومفيش علم قطع', () => {
    // الحد نفسه: 20000 صف مش أكبر من السقف، فمفيش قطع ولا truncatedByDefault.
    const result = applyRowCaps(rows(DEFAULT_TABLE_ROW_LIMIT));
    expect(result.rows).toHaveLength(20_000);
    expect(result.truncated).toBe(0);
    expect(result.truncatedByDefault).toBe(false);
  });

  it('السقف الافتراضي بيقطع على 60000 صف بنفس الأرقام', () => {
    // حجم تاني للمسار الافتراضي: الطفرة اللي بتخرّب المسار ده فوق 30000 صف
    // كانت بتعدّي لأن الاختبار الوحيد كان على 25000.
    const result = applyRowCaps(rows(60_000));
    expect(result.rows).toHaveLength(20_000);
    expect(result.truncated).toBe(40_000);
    expect(result.truncatedByDefault).toBe(true);
  });

  it('row_limits صريح أعلى من الافتراضي بيتحترم', () => {
    const result = applyRowCaps(rows(25_000), 30_000);
    expect(result.rows).toHaveLength(25_000);
    expect(result.truncated).toBe(0);
    expect(result.truncatedByDefault).toBe(false);
  });

  it('row_limits صريح أقل من الافتراضي بيتنفّذ ومش بيتحسب افتراضي', () => {
    const result = applyRowCaps(rows(100), 40);
    expect(result.rows).toHaveLength(40);
    expect(result.truncated).toBe(60);
    expect(result.truncatedByDefault).toBe(false);
  });

  it('قيمة صريحة بايظة بتترجع للسقف الافتراضي', () => {
    for (const bad of [-1, 2.5, Number.NaN]) {
      const result = applyRowCaps(rows(25_000), bad);
      expect(result.rows).toHaveLength(20_000);
      expect(result.truncatedByDefault).toBe(true);
    }
  });

  it('رسالة الرفض بتقول الرقم وطريقة الرفع', () => {
    expect(BODY_TOO_LARGE_HELP).toContain('8');
    expect(BODY_TOO_LARGE_HELP).toContain('row_limits');
    expect(BODY_TOO_LARGE_HELP).toContain('قسّم');
    expect(ROW_LIMIT_HELP).toContain('50000');
    expect(ROW_LIMIT_HELP).toContain('row_limits');
  });
});
