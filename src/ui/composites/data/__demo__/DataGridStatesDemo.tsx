import * as React from "react";
import { DataGrid } from "@/ui/composites/data/DataGrid";
import { DENSITY_SPECS } from "@/ui/composites/data/density";
import { FINANCIAL_STATES } from "@/ui/composites/data/financialStates";
import type {
  ColumnDef,
  FinancialStateName,
  GridPermission,
  GridUIEvent,
  SortState,
} from "@/ui/contracts";

interface Row extends Record<string, unknown> {
  id: string;
  number: string;
  customer: string;
  total: number;
  due: string;
  state: FinancialStateName;
}

const STATES = Object.keys(FINANCIAL_STATES) as FinancialStateName[];

const CUSTOMERS = [
  "شركة النور للتجارة",
  "مؤسسة الأمل",
  "Al-Ahram Trading Co.",
  "مصنع الدلتا للبلاستيك",
  "شركة الرياض للمقاولات",
  "أولاد الشيخ",
  "Cairo Textiles LLC",
  "مخازن الشرق",
  "مطاحن الصعيد",
  "شركة الدقي للاستيراد",
  "النيل للمقاولات",
  "شركة المستقبل",
];

const rows: Row[] = STATES.map((state, index) => ({
  id: `INV-${1000 + index}`,
  number: `INV-2026-${String(1000 + index)}`,
  customer: CUSTOMERS[index % CUSTOMERS.length],
  total: [
    125450.5, 9800, 1452380.75, 0, 63210, 274500.25, 12000, 875000, 4300.5,
    198700, 76000, 15400,
  ][index],
  due: [
    "2026-12-15",
    "2026-12-18",
    "2026-11-30",
    "2026-12-31",
    "2026-12-20",
    "2026-12-22",
    "2026-12-25",
    "2026-12-28",
    "2027-01-05",
    "2027-01-10",
    "2027-01-12",
    "2027-01-15",
  ][index],
  state,
}));

const columns: ReadonlyArray<ColumnDef<Row>> = [
  {
    id: "number",
    header: "رقم الفاتورة",
    accessor: "number",
    kind: "code",
    sortable: true,
  },
  {
    id: "customer",
    header: "العميل",
    accessor: "customer",
    kind: "text",
    sortable: true,
  },
  {
    id: "total",
    header: "الإجمالي",
    accessor: "total",
    kind: "amount",
    align: "end",
    sortable: true,
  },
  {
    id: "due",
    header: "الاستحقاق",
    accessor: "due",
    kind: "date",
    align: "end",
  },
  { id: "state", header: "الحالة", accessor: "state", kind: "state" },
  {
    id: "actions",
    header: "أفعال",
    kind: "actions",
    actions: [
      { id: "open", label: "فتح", permission: "view" },
      { id: "edit", label: "تعديل", permission: "edit" },
      { id: "approve", label: "اعتماد", permission: "approve" },
      { id: "delete", label: "حذف", permission: "delete", destructive: true },
    ],
  },
];

const ALL_PERMISSIONS: GridPermission[] = [
  "view",
  "create",
  "edit",
  "delete",
  "approve",
  "export",
  "print",
];
const NO_APPROVE: GridPermission[] = ["view", "edit", "delete"];

export function DataGridStatesDemo() {
  const [density, setDensity] = React.useState<"compact" | "comfortable">(
    "compact",
  );
  const [sort, setSort] = React.useState<SortState | undefined>(undefined);
  const [loadState, setLoadState] = React.useState<
    "ready" | "loading" | "empty" | "error"
  >("ready");
  const [permissions, setPermissions] =
    React.useState<GridPermission[]>(ALL_PERMISSIONS);
  const [lastEvent, setLastEvent] = React.useState<string>("—");

  const onEvent = (event: GridUIEvent) => {
    setLastEvent(event.type);
    if (event.type === "grid.sort.change") {
      setSort({
        columnId: event.payload.columnId,
        direction: event.payload.direction,
      });
    }
  };

  const button = (active: boolean) =>
    `rounded-md border px-2.5 py-1 text-xs font-medium ${
      active
        ? "border-primary bg-primary/10 text-primary-text"
        : "border-border bg-background text-muted-foreground"
    }`;

  return (
    <div dir="rtl" className="min-h-screen bg-background p-6 text-foreground">
      <div className="mx-auto max-w-6xl space-y-4">
        <header className="flex flex-wrap items-end justify-between gap-3 border-b border-border pb-3">
          <div>
            <h1 className="text-lg font-semibold">
              DataGrid — العقد على ١٢ حالة مالية
            </h1>
            <p className="text-xs text-muted-foreground">
              كثافة {density} · صف {DENSITY_SPECS[density].rowHeightPx}px · حشو{" "}
              {DENSITY_SPECS[density].cellPaddingPx}px · نص{" "}
              {DENSITY_SPECS[density].fontSizePx}px
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <button
              type="button"
              className={button(density === "compact")}
              onClick={() => setDensity("compact")}
            >
              Compact
            </button>
            <button
              type="button"
              className={button(density === "comfortable")}
              onClick={() => setDensity("comfortable")}
            >
              Comfortable
            </button>
            <span className="mx-1 h-4 w-px bg-border" />
            {(["ready", "loading", "empty", "error"] as const).map((state) => (
              <button
                key={state}
                type="button"
                className={button(loadState === state)}
                onClick={() => setLoadState(state)}
              >
                {state}
              </button>
            ))}
            <span className="mx-1 h-4 w-px bg-border" />
            <button
              type="button"
              className={button(permissions.length === NO_APPROVE.length)}
              onClick={() =>
                setPermissions(
                  permissions.length === NO_APPROVE.length
                    ? ALL_PERMISSIONS
                    : NO_APPROVE,
                )
              }
            >
              {permissions.length === NO_APPROVE.length
                ? "بدون صلاحية اعتماد"
                : "كل الصلاحيات"}
            </button>
          </div>
        </header>

        <DataGrid
          rows={rows}
          columns={columns}
          getRowId={(row) => row.id}
          ariaLabel="جدول الفواتير"
          density={density}
          sort={sort}
          loadState={loadState}
          permissions={permissions}
          onEvent={onEvent}
          onRetry={() => setLoadState("ready")}
          emptyTitle="لا توجد فواتير"
          emptyDescription="ابدأ بإنشاء أول فاتورة."
          errorTitle="تعذر تحميل الفواتير"
          errorDescription="الخادم لم يستجب. جرّب تاني."
          printSpec={{
            repeatHeader: true,
            avoidRowSplit: true,
            showTotals: true,
          }}
        />

        <p className="text-xs text-muted-foreground">آخر حدث: {lastEvent}</p>
      </div>
    </div>
  );
}
