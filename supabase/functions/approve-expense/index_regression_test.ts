// اختبار انحدار: اعتماد مصروف نقدي ما بيغيّرش رصيد الخزنة من الـedge.
//
// العيب اللي بيقفله (approve-expense قبل f0ac6e23): الـedge كان بيكتب
// cash_registers.current_balance بنفسه (قراءة-تعديل-كتابة في JS)، وبعدها بيحاول
// يدخل cash_transactions بنوع 'withdrawal' بمبلغ سالب — وتريجر الخزنة بيرفض النوع
// ده، والكود مش بيفحص خطأ الإدخال. النتيجة: الرصيد بيتغيّر والحركة مبتتسجلش.
//
// بعد f0ac6e23: القرار في public.decide_expense()، وحركة الخزنة بتتكتب بتريجر
// sync_expense_cash_movement جوه نفس المعاملة. الـedge مبقالوش أي كتابة على
// cash_registers ولا cash_transactions.
//
// التشغيل:
//   git show f0ac6e23^:supabase/functions/approve-expense/index.ts > index_before.ts
//   APPROVE_EXPENSE_MODULE=./index_before.ts deno test --allow-all --no-check \
//     --import-map=../_test/import_map.json index_regression_test.ts   # يفشل
//   APPROVE_EXPENSE_MODULE=./index.ts        deno test --allow-all --no-check \
//     --import-map=../_test/import_map.json index_regression_test.ts   # يعدّي

import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const USER_ID = "00000000-0000-4000-8000-0000000000c1";
const TENANT_ID = "00000000-0000-4000-8000-0000000000c2";
const EXPENSE_ID = "00000000-0000-4000-8000-0000000000c3";
const REGISTER_ID = "00000000-0000-4000-8000-0000000000c4";

type Write = { table: string; values: unknown };

function installFake() {
  const updates: Write[] = [];
  const inserts: Write[] = [];
  (globalThis as unknown as { __fake: unknown }).__fake = {
    claims: () => ({ data: { claims: { sub: USER_ID, role: "authenticated" } }, error: null }),
    row: (table: string) => {
      if (table === "expenses") {
        return {
          data: {
            id: EXPENSE_ID,
            tenant_id: TENANT_ID,
            expense_number: "EXP-REG-1",
            amount: 75,
            status: "pending",
            register_id: REGISTER_ID,
            description: "مصروف اختبار",
            created_by: USER_ID,
          },
          error: null,
        };
      }
      if (table === "cash_registers") {
        return { data: { current_balance: 1000 }, error: null };
      }
      if (table === "user_tenants") {
        return { data: { tenant_id: TENANT_ID }, error: null };
      }
      return { data: null, error: null };
    },
    rpc: (name: string) => {
      if (name === "decide_expense") {
        return { data: { status: "approved", actor: USER_ID }, error: null };
      }
      return { data: true, error: null };
    },
    updates,
    inserts,
    failUpdates: [],
  };
  return { updates, inserts };
}

Deno.env.set("SUPABASE_URL", "http://localhost:54321");
Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");

const target = Deno.env.get("APPROVE_EXPENSE_MODULE") ?? "./index.ts";
await import(target);

Deno.test("approve-expense: الـedge ما بيكتبش رصيد خزنة ولا حركة نقدية", async () => {
  const { updates, inserts } = installFake();
  const handler = (globalThis as unknown as { __handler?: (r: Request) => Promise<Response> })
    .__handler;
  if (!handler) throw new Error("الـhandler ماتلقفش — serve مش اتقلّد");

  await handler(
    new Request("http://localhost/approve-expense", {
      method: "POST",
      headers: {
        "Authorization": "Bearer test-token",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ expense_id: EXPENSE_ID, action: "approve" }),
    }),
  );

  const registerWrites = updates.filter((u) => u.table === "cash_registers");
  assertEquals(
    registerWrites.length,
    0,
    `الـedge كتب رصيد الخزنة بنفسه: ${JSON.stringify(registerWrites)}`,
  );

  const cashInserts = inserts.filter((i) => i.table === "cash_transactions");
  assertEquals(
    cashInserts.length,
    0,
    `الـedge كتب حركة نقدية بنفسه: ${JSON.stringify(cashInserts)}`,
  );
});
