/**
 * Preview data source. The published database is frozen, so this replaces the client
 * with three fixture invoices: paid, partially paid, and unpaid (due for collection).
 * Everything above it, the hooks and the page, runs unchanged.
 */

const CUSTOMERS = [
  { id: "c1", name: "شركة النيل للتجارة" },
  { id: "c2", name: "مؤسسة الدلتا للمقاولات" },
  { id: "c3", name: "مطاعم الأهرام" },
];

const INVOICES = [
  {
    id: "inv-1",
    invoice_number: "INV-2026-0001",
    customer_id: "c1",
    customers: { name: "شركة النيل للتجارة" },
    total_amount: 25000,
    paid_amount: 25000,
    discount_amount: 0,
    tax_amount: 0,
    payment_status: "paid",
    approval_status: "approved",
    created_at: "2026-11-20T10:15:00+02:00",
    due_date: "2026-12-05",
    notes: null,
  },
  {
    id: "inv-2",
    invoice_number: "INV-2026-0002",
    customer_id: "c2",
    customers: { name: "مؤسسة الدلتا للمقاولات" },
    total_amount: 48000,
    paid_amount: 18000,
    discount_amount: 0,
    tax_amount: 0,
    payment_status: "partial",
    approval_status: "approved",
    created_at: "2026-12-01T09:00:00+02:00",
    due_date: "2026-12-20",
    notes: null,
  },
  {
    id: "inv-3",
    invoice_number: "INV-2026-0003",
    customer_id: "c3",
    customers: { name: "مطاعم الأهرام" },
    total_amount: 12500,
    paid_amount: 0,
    discount_amount: 0,
    tax_amount: 0,
    payment_status: "pending",
    approval_status: "pending",
    created_at: "2026-12-06T14:30:00+02:00",
    due_date: "2026-12-15",
    notes: null,
  },
];

function rowsFor(table: string): unknown[] {
  if (table === "invoices") return INVOICES;
  if (table === "customers") return CUSTOMERS;
  return [];
}

function singleFor(table: string) {
  const row = rowsFor(table)[0] ?? null;
  return Promise.resolve({ data: row, error: null });
}

function builder(table: string): unknown {
  const rows = rowsFor(table);
  const result = { data: rows, error: null, count: rows.length, status: 200, statusText: "OK" };
  const chain: unknown = new Proxy(
    {},
    {
      get(_target, prop) {
        if (prop === "then") return (resolve: (v: unknown) => void) => Promise.resolve(result).then(resolve);
        if (prop === "single" || prop === "maybeSingle") return () => singleFor(table);
        if (prop === "throwOnError") return () => chain;
        return (..._args: unknown[]) => chain;
      },
    },
  );
  return chain;
}

export const supabase = {
  from: (table: string) => builder(table),
  rpc: async () => ({ data: null, error: null }),
  auth: {
    getSession: async () => ({ data: { session: { user: { id: "00000000-0000-0000-0000-000000000001" } } }, error: null }),
    getUser: async () => ({ data: { user: { id: "00000000-0000-0000-0000-000000000001" } }, error: null }),
    onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
    signOut: async () => ({ error: null }),
  },
  channel: () => {
    const channel: Record<string, unknown> = {};
    channel.on = () => channel;
    channel.subscribe = () => channel;
    channel.unsubscribe = async () => {};
    return channel;
  },
  removeChannel: async () => {},
  storage: { from: () => ({ upload: async () => ({ error: null }), getPublicUrl: () => ({ data: { publicUrl: "" } }) }) },
  functions: { invoke: async () => ({ data: null, error: null }) },
};
