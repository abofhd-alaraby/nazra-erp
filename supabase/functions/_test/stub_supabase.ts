// بديل محلي لـ@supabase/supabase-js في اختبارات الانحدار.
// الاختبار بيمرّر الحالة من globalThis.__fake، فالسلوك محكوم بالكامل من الاختبار.

type Row = { data: unknown; error: unknown };

export type FakeState = {
  claims: () => Row;
  rpc: (name: string, args: unknown) => Row;
  row: (table: string) => Row;
  updates: { table: string; values: Record<string, unknown> }[];
  inserts: { table: string; values: unknown }[];
  failUpdates: string[];
};

function state(): FakeState {
  return (globalThis as unknown as { __fake: FakeState }).__fake;
}

export function createClient(_url: string, _key: string, _opts?: unknown) {
  const builder = (table: string) => {
    let op: "select" | "update" | "insert" | null = null;
    const q: Record<string, unknown> = {};
    const chain = () => q;
    Object.assign(q, {
      select: () => {
        if (op === null) op = "select";
        return q;
      },
      eq: chain,
      neq: chain,
      in: chain,
      is: chain,
      gte: chain,
      lte: chain,
      order: chain,
      limit: chain,
      match: chain,
      maybeSingle: async () => state().row(table),
      single: async () => state().row(table),
      update: (values: Record<string, unknown>) => {
        op = "update";
        state().updates.push({ table, values });
        return q;
      },
      insert: (values: unknown) => {
        op = "insert";
        state().inserts.push({ table, values });
        return q;
      },
      delete: chain,
      then: (resolve: (v: unknown) => unknown) => {
        if (op === "update" && state().failUpdates.includes(table)) {
          return resolve({ data: null, error: { message: `UPDATE_FAILED on ${table}` } });
        }
        return resolve({ data: [], error: null });
      },
    });
    return q;
  };

  return {
    auth: {
      getClaims: async () => state().claims(),
      getUser: async () => state().claims(),
    },
    from: builder,
    rpc: async (name: string, args: unknown) => state().rpc(name, args),
    functions: { invoke: async () => ({ data: null, error: null }) },
  };
}

export default { createClient };
