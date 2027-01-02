// اختبار انحدار: دفعة ما بتتسجّلش والفاتورة بتفضل معلقة.
//
// العيب اللي بيقفله (process-payment قبل 94ab395c): الـedge كان بيدخل صف الدفعة
// الأول، وبعدها بيحدّث الفاتورة؛ ولو التحديث فشل كان بيكمّل ويكتب في اللوج
// «Don't fail - payment was created» ويرجّع success:true. النتيجة: صف دفعة
// موجود والفاتورة pending للأبد.
//
// التشغيل:
//   git show 94ab395c^:supabase/functions/process-payment/index.ts > index_before.ts
//   PROCESS_PAYMENT_MODULE=./index_before.ts deno test --allow-all --no-check \
//     --import-map=../_test/import_map.json index_regression_test.ts   # يفشل
//   PROCESS_PAYMENT_MODULE=./index.ts        deno test --allow-all --no-check \
//     --import-map=../_test/import_map.json index_regression_test.ts   # يعدّي

import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const USER_ID = "00000000-0000-4000-8000-0000000000b1";
const TENANT_ID = "00000000-0000-4000-8000-0000000000b2";
const CUSTOMER_ID = "00000000-0000-4000-8000-0000000000b3";
const INVOICE_ID = "00000000-0000-4000-8000-0000000000b4";

type Insert = { table: string; values: unknown };

function installFake() {
  const inserts: Insert[] = [];
  (globalThis as unknown as { __fake: unknown }).__fake = {
    claims: () => ({ data: { claims: { sub: USER_ID, role: "authenticated" } }, error: null }),
    row: (table: string) => {
      if (table === "customers") {
        return { data: { id: CUSTOMER_ID, name: "عميل", current_balance: 0 }, error: null };
      }
      if (table === "invoices") {
        return {
          data: {
            id: INVOICE_ID,
            invoice_number: "REG-PAY-1",
            total_amount: 500,
            paid_amount: 0,
            payment_status: "pending",
          },
          error: null,
        };
      }
      if (table === "payments") {
        return { data: { id: "00000000-0000-4000-8000-0000000000b5", payment_number: "PAY-REG-1" }, error: null };
      }
      if (table === "user_tenants") {
        return { data: { tenant_id: TENANT_ID }, error: null };
      }
      return { data: null, error: null };
    },
    rpc: (name: string) => {
      // الترحيل الذرّي بيفشل — ده جوهر السيناريو
      if (name === "create_payment_posted") {
        return { data: null, error: { message: "POSTING_FAILED: حساب AR مش موجود", code: "P0001" } };
      }
      return { data: true, error: null };
    },
    updates: [],
    inserts,
    // تحديث الفاتورة بيفشل — ده اللي كان بيتبلع في النسخة القديمة
    failUpdates: ["invoices"],
  };
  return inserts;
}

// الـhandler بيتلتقط من std/http/server.ts عن طريق الـimport map (stub_serve.ts).

Deno.env.set("SUPABASE_URL", "http://localhost:54321");
Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");

const target = Deno.env.get("PROCESS_PAYMENT_MODULE") ?? "./index.ts";
await import(target);

Deno.test("process-payment: فشل الترحيل ما بيسيبش صف دفعة", async () => {
  const inserts = installFake();
  const handler = (globalThis as unknown as { __handler?: (r: Request) => Promise<Response> }).__handler;
  if (!handler) throw new Error("الـhandler ماتلقفش — serve مش اتقلّد");

  const res = await handler(
    new Request("http://localhost/process-payment", {
      method: "POST",
      headers: {
        "Authorization": "Bearer test-token",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        payment_data: {
          customer_id: CUSTOMER_ID,
          invoice_id: INVOICE_ID,
          amount: 100,
          payment_method: "cash",
        },
      }),
    }),
  );

  const body = await res.json();

  // ١) الرد لازم يقول فشل
  assertEquals(body.success, false, `الرد قال نجاح رغم فشل الترحيل: ${JSON.stringify(body)}`);

  // ٢) ومفيش صف دفعة اتكتب
  const paymentRows = inserts.filter((i) => i.table === "payments");
  assertEquals(paymentRows.length, 0, `صف دفعة اتكتب والفاتورة ما اتحدّثتش: ${JSON.stringify(paymentRows)}`);
});
