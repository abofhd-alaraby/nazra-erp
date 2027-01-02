// اختبار انحدار: اعتماد فاتورة والترحيل يا الاتنين يا ولا واحد.
//
// العيب اللي بيقفله (approve-invoice قبل dcff9bb6): الـedge كان بيكتب
// approval_status='approved' الأول، وبعدها بينادي الترحيل؛ ولو الترحيل رمى،
// الاستثناء كان بيتبلع والرد بيرجع success:true «تم اعتماد الفاتورة بنجاح».
// النتيجة: فاتورة معتمدة بلا قيد، والمستخدم شايف نجاح.
//
// الاختبار بيشتغل على موديول بيتحدد من APPROVE_INVOICE_MODULE:
//   * على النسخة الأب (index_before.ts) بيفشل — الرد success:true وفيه كتابة approved.
//   * على النسخة الحالية (index.ts) بيعدّي — الرد success:false ومفيش كتابة.
//
// التشغيل:
//   git show dcff9bb6^:supabase/functions/approve-invoice/index.ts > index_before.ts
//   APPROVE_INVOICE_MODULE=./index_before.ts deno test --allow-all --no-check \
//     --import-map=../_test/import_map.json index_regression_test.ts   # يفشل
//   APPROVE_INVOICE_MODULE=./index.ts        deno test --allow-all --no-check \
//     --import-map=../_test/import_map.json index_regression_test.ts   # يعدّي

import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const USER_ID = "00000000-0000-4000-8000-0000000000a1";
const TENANT_ID = "00000000-0000-4000-8000-0000000000a2";
const INVOICE_ID = "00000000-0000-4000-8000-0000000000a3";

type Update = { table: string; values: Record<string, unknown> };

function installFake() {
  const updates: Update[] = [];
  (globalThis as unknown as { __fake: unknown }).__fake = {
    claims: () => ({ data: { claims: { sub: USER_ID, role: "authenticated" } }, error: null }),
    row: (table: string) => {
      if (table === "invoices") {
        return {
          data: {
            id: INVOICE_ID,
            tenant_id: TENANT_ID,
            invoice_number: "REG-1",
            approval_status: "pending",
            status: "pending",
            total_amount: 200,
            customers: { name: "عميل" },
          },
          error: null,
        };
      }
      if (table === "user_tenants") {
        return { data: { tenant_id: TENANT_ID }, error: null };
      }
      return { data: null, error: null };
    },
    rpc: (name: string) => {
      // كل نداءات الترحيل بترجع فشل — ده جوهر السيناريو
      if (name === "approve_invoice_posted" || name === "post_document_atomic") {
        return { data: null, error: { message: "POSTING_FAILED: حساب AR مش موجود", code: "P0001" } };
      }
      return { data: true, error: null };
    },
    updates,
    inserts: [],
  };
  return updates;
}

// الـhandler بيتلتقط: approve-invoice بينادي Deno.serve مباشرة، فالاختبار بيقلّده.
let handler: ((req: Request) => Promise<Response>) | null = null;
(Deno as unknown as { serve: unknown }).serve = (
  h: (req: Request) => Promise<Response>,
) => {
  handler = h;
  (globalThis as unknown as { __handler: unknown }).__handler = h;
  return { finished: Promise.resolve(), shutdown: async () => {}, ref: () => {}, unref: () => {} };
};

Deno.env.set("SUPABASE_URL", "http://localhost:54321");
Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");

const target = Deno.env.get("APPROVE_INVOICE_MODULE") ?? "./index.ts";
await import(target);

Deno.test("approve-invoice: فشل الترحيل ما بيرجّعش نجاح وما بيسيبش اعتماد", async () => {
  const updates = installFake();
  const handler = (globalThis as unknown as { __handler?: (r: Request) => Promise<Response> })
    .__handler;
  if (!handler) throw new Error("الـhandler ماتلقفش — Deno.serve مش اتقلّد");

  const res = await handler(
    new Request("http://localhost/approve-invoice", {
      method: "POST",
      headers: {
        "Authorization": "Bearer test-token",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ invoice_id: INVOICE_ID, action: "approve" }),
    }),
  );

  const body = await res.json();

  // ١) الرد لازم يقول فشل، مش «تم اعتماد الفاتورة بنجاح»
  assertEquals(
    body.success,
    false,
    `الرد قال نجاح رغم إن الترحيل فشل: ${JSON.stringify(body)}`,
  );

  // ٢) ومفيش كتابة اعتماد حصلت
  const approved = updates.filter(
    (u) => u.table === "invoices" && u.values?.approval_status === "approved",
  );
  assertEquals(
    approved.length,
    0,
    `الفاتورة اتكتبت معتمدة بلا قيد: ${JSON.stringify(approved)}`,
  );
});
