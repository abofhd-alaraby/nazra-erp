/**
 * The live preview — the approved v13 panel: two tool rows, then the screen.
 *
 * The three screens are the real shapes of the app (invoice list, item grid,
 * dashboard) drawn from the preview's tokens only. Device, mode, zoom and the
 * type/shape controls change this panel and nothing else.
 */
import { useState, type CSSProperties } from "react";
import { Maximize2, Pin } from "@/ui/icons";
import { cn } from "@/lib/utils";
import { rampByKey, type RampKey } from "@/ui/tokens/neutralRamps";
import type { ContrastTarget, PreviewMode } from "./ColorCards";
import type { EditorDraft } from "./sections";

export type ScreenKey = "inv" | "grid" | "dash";
type Device = "desk" | "mob";

const screens: { key: ScreenKey; label: string }[] = [
  { key: "inv", label: "فاتورة" },
  { key: "grid", label: "جدول" },
  { key: "dash", label: "داشبورد" },
];

const devices: { key: Device; label: string }[] = [
  { key: "desk", label: "سطح مكتب" },
  { key: "mob", label: "موبايل" },
];

const modes: { key: PreviewMode; label: string }[] = [
  { key: "light", label: "فاتح" },
  { key: "dark", label: "داكن" },
  { key: "hc", label: "تباين عالي" },
];

const statusStyles: Record<string, { label: string; className: string }> = {
  paid: { label: "مدفوعة", className: "ds-chip ds-chip-paid" },
  late: { label: "متأخرة", className: "ds-chip ds-chip-late" },
  part: { label: "جزئية", className: "ds-chip ds-chip-part" },
  draft: { label: "مسودة", className: "ds-chip ds-chip-draft" },
};

type StatusKey = keyof typeof statusStyles;

const invoices: Array<[string, string, StatusKey, string, string]> = [
  ["1042", "شركة أولاد الشيخ", "paid", "12,400", "18 ديسمبر"],
  ["1041", "مؤسسة النيل للتجارة", "late", "3,850", "17 ديسمبر"],
  ["1040", "محمد العربي", "part", "7,200", "17 ديسمبر"],
  ["1039", "مخازن الدلتا", "draft", "1,900", "16 ديسمبر"],
  ["1038", "شركة أفق للمقاولات", "paid", "24,600", "15 ديسمبر"],
  ["1037", "مؤسسة الشرق للشلاتر", "late", "5,300", "14 ديسمبر"],
  ["1036", "معرض النور للأجهزة", "paid", "18,750", "13 ديسمبر"],
  ["1035", "مؤسسة النور للتوزيع", "part", "9,450", "12 ديسمبر"],
  ["1034", "شركة النصر للصناعات", "paid", "31,200", "11 ديسمبر"],
  ["1033", "مؤسسة الأمل", "draft", "2,150", "10 ديسمبر"],
  ["1032", "شركة الرواد", "paid", "14,900", "9 ديسمبر"],
  ["1031", "مؤسسة السلام", "part", "6,400", "9 ديسمبر"],
  ["1030", "مخازن طنطا", "late", "2,700", "8 ديسمبر"],
  ["1029", "شركة البناء الحديث", "paid", "21,300", "7 ديسمبر"],
];

const items: Array<[string, string, string, string, StatusKey]> = [
  ["60×60", "رام", "175", "80", "paid"],
  ["80×80", "بورسلين", "320", "95", "part"],
  ["120×60", "بورسلين", "395", "120", "late"],
  ["50×50", "سيراميك مصري", "90", "45", "paid"],
  ["60×120", "بورسلين", "245", "110", "paid"],
  ["80×60", "بورسلين", "180", "75", "part"],
];

const bars = [45, 62, 38, 80, 55, 70];
const movements: Array<[string, string]> = [
  ["فاتورة 1042", "12,400"],
  ["فاتورة 1041", "3,850"],
  ["مرتجع 311", "−700"],
  ["فاتورة 1040", "7,200"],
];

const cellStyle = {
  height: "var(--ds-row-h)",
  paddingInline: "var(--ds-cell-px)",
} as CSSProperties;
const cellClass = "border-b border-border/60";

function StatusChip({ status }: { status: StatusKey }) {
  const style = statusStyles[status];
  return (
    <span
      className={cn(
        "inline-flex h-[23px] items-center gap-[5px] rounded-sm px-2 text-xs font-bold",
        style.className,
      )}
    >
      <span className="h-1.5 w-1.5 rounded-full bg-current" />
      {style.label}
    </span>
  );
}

function ScreenBar({
  title,
  actions,
}: {
  title: string;
  actions: Array<{ label: string; primary?: boolean }>;
}) {
  return (
    <div className="flex items-center justify-between border-b border-border bg-card px-[13px] py-[11px]">
      <h4 className="text-sm font-extrabold text-foreground">{title}</h4>
      <div className="flex gap-1.5">
        {actions.map((action) => (
          <span
            key={action.label}
            className={cn(
              "flex h-7 items-center rounded-sm border px-[10px] text-xs font-extrabold",
              action.primary
                ? "border-transparent bg-primary text-primary-foreground"
                : "border-border bg-card text-foreground",
            )}
          >
            {action.label}
          </span>
        ))}
      </div>
    </div>
  );
}

function TableHead({
  children,
  width,
}: {
  children: React.ReactNode;
  width: string;
}) {
  return (
    <th
      className="border-b border-border text-start text-xs font-bold text-muted-foreground"
      style={{ ...cellStyle, height: 34, width }}
    >
      {children}
    </th>
  );
}

function InvoiceScreen({ mobile }: { mobile: boolean }) {
  const total = invoices.reduce(
    (sum, row) => sum + Number(row[3].replace(/,/g, "")),
    0,
  );
  return (
    <>
      <ScreenBar
        title="فواتير المبيعات"
        actions={[{ label: "تصدير" }, { label: "فاتورة جديدة", primary: true }]}
      />
      <div className="flex flex-1 flex-col overflow-hidden px-3 py-[10px]">
        <table
          className="w-full flex-1 border-collapse"
          style={{ fontSize: "var(--ds-table-size)" }}
        >
          <thead>
            <tr>
              <TableHead width="13%">رقم</TableHead>
              <TableHead width="34%">العميل</TableHead>
              <TableHead width="19%">الحالة</TableHead>
              <TableHead width="17%">الإجمالي</TableHead>
              {mobile ? null : <TableHead width="17%">التاريخ</TableHead>}
            </tr>
          </thead>
          <tbody>
            {invoices.map(([id, customer, status, total, date]) => (
              <tr key={id}>
                <td
                  className={cn(cellClass, "font-bold tabular-nums")}
                  style={cellStyle}
                >
                  {id}
                </td>
                <td className={cellClass} style={cellStyle}>
                  {customer}
                </td>
                <td className={cellClass} style={cellStyle}>
                  <StatusChip status={status} />
                </td>
                <td
                  className={cn(cellClass, "font-bold tabular-nums")}
                  style={cellStyle}
                >
                  {total}
                </td>
                {mobile ? null : (
                  <td
                    className={cn(cellClass, "text-muted-foreground")}
                    style={cellStyle}
                  >
                    {date}
                  </td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="flex items-center justify-between border-t border-border bg-card px-[13px] py-[9px] text-xs font-bold text-muted-foreground">
        <span>{invoices.length} فاتورة</span>
        <span>
          الإجمالي{" "}
          <b className="text-body text-foreground tabular-nums">
            {total.toLocaleString("en-US")}
          </b>{" "}
          ج.م
        </span>
      </div>
    </>
  );
}

function GridScreen({ mobile }: { mobile: boolean }) {
  const stockValue = items.reduce(
    (sum, row) => sum + Number(row[2]) * Number(row[3]),
    0,
  );
  return (
    <>
      <ScreenBar
        title="الأصناف"
        actions={[{ label: "تصدير" }, { label: "صنف جديد", primary: true }]}
      />
      <div className="flex flex-1 flex-col overflow-hidden px-3 py-[10px]">
        <table
          className="w-full border-collapse"
          style={{ fontSize: "var(--ds-table-size)" }}
        >
          <thead>
            <tr>
              <TableHead width="16%">الكود</TableHead>
              <TableHead width="30%">الصنف</TableHead>
              <TableHead width="16%">المخزون</TableHead>
              {mobile ? null : <TableHead width="14%">السعر</TableHead>}
              <TableHead width="24%">الحالة</TableHead>
            </tr>
          </thead>
          <tbody>
            {items.map(([code, name, stock, price, status]) => (
              <tr key={code}>
                <td
                  className={cn(cellClass, "font-bold tabular-nums")}
                  style={cellStyle}
                >
                  {code}
                </td>
                <td className={cellClass} style={cellStyle}>
                  {name}
                </td>
                <td
                  className={cn(cellClass, "font-bold tabular-nums")}
                  style={cellStyle}
                >
                  {stock}
                </td>
                {mobile ? null : (
                  <td
                    className={cn(cellClass, "font-bold tabular-nums")}
                    style={cellStyle}
                  >
                    {price}
                  </td>
                )}
                <td className={cellClass} style={cellStyle}>
                  <StatusChip status={status} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="flex items-center justify-between border-t border-border bg-card px-[13px] py-[9px] text-xs font-bold text-muted-foreground">
        <span>{items.length} صنف</span>
        <span>
          قيمة المخزون{" "}
          <b className="text-body text-foreground tabular-nums">
            {stockValue.toLocaleString("en-US")}
          </b>{" "}
          ج.م
        </span>
      </div>
    </>
  );
}

function DashScreen({ mobile }: { mobile: boolean }) {
  const kpis = [
    {
      label: "مبيعات اليوم",
      value: "48,250",
      hint: "+12%",
      tone: "text-success-text",
    },
    {
      label: "فواتير متأخرة",
      value: "3",
      hint: "تحتاج متابعة",
      tone: "text-destructive-text",
    },
    {
      label: "عملاء نشطين",
      value: "126",
      hint: "هذا الشهر",
      tone: "text-muted-foreground",
    },
    {
      label: "مخزون منخفض",
      value: "7",
      hint: "أصناف",
      tone: "text-warning-text",
    },
  ];
  return (
    <>
      <ScreenBar title="لوحة التحكم" actions={[{ label: "هذا الشهر" }]} />
      <div className="flex flex-1 flex-col overflow-hidden px-3 py-[10px]">
        <div
          className={cn(
            "mb-[11px] grid",
            mobile ? "grid-cols-2" : "grid-cols-4",
          )}
          style={{ gap: "var(--ds-gap)" }}
        >
          {kpis.map((kpi) => (
            <div
              key={kpi.label}
              className="rounded-md border border-border bg-card p-[10px]"
              style={{ borderRadius: "var(--ds-radius)" }}
            >
              <span className="block text-xs font-bold text-muted-foreground">
                {kpi.label}
              </span>
              <b className="mt-0.5 block text-lg font-extrabold tabular-nums text-foreground">
                {kpi.value}
              </b>
              <i className={cn("text-xs font-bold not-italic", kpi.tone)}>
                {kpi.hint}
              </i>
            </div>
          ))}
        </div>
        <div
          className={cn(
            "grid",
            mobile ? "grid-cols-1" : "grid-cols-[1.4fr_1fr]",
          )}
          style={{ gap: "var(--ds-gap)" }}
        >
          <div
            className="border border-border bg-card p-[11px]"
            style={{ borderRadius: "var(--ds-radius)" }}
          >
            <h5 className="mb-[9px] text-xs font-extrabold text-foreground">
              المبيعات آخر ٦ أيام
            </h5>
            <div className="flex h-[110px] items-end gap-[9px]">
              {bars.map((height) => (
                <div
                  key={height}
                  className="flex-1 rounded-t-sm bg-primary/90"
                  style={{ height: `${height}%` }}
                />
              ))}
            </div>
          </div>
          <div
            className="border border-border bg-card p-[11px]"
            style={{ borderRadius: "var(--ds-radius)" }}
          >
            <h5 className="mb-[9px] text-xs font-extrabold text-foreground">
              آخر الحركات
            </h5>
            <div className="flex flex-col gap-2">
              {movements.map(([label, value]) => (
                <div
                  key={label}
                  className="flex items-center justify-between border-b border-border/60 pb-[7px] text-xs last:border-b-0 last:pb-0"
                >
                  <span className="text-foreground">{label}</span>
                  <b className="font-extrabold tabular-nums text-foreground">
                    {value}
                  </b>
                </div>
              ))}
            </div>
          </div>
        </div>
      </div>
    </>
  );
}

interface PreviewPanelProps {
  ramp: RampKey;
  mode: PreviewMode;
  onMode: (mode: PreviewMode) => void;
  screen: ScreenKey;
  onScreen: (screen: ScreenKey) => void;
  draft: EditorDraft;
  target: ContrastTarget;
  pinned: boolean;
  onPin: (pinned: boolean) => void;
}

export function PreviewPanel({
  ramp,
  mode,
  onMode,
  screen,
  onScreen,
  draft,
  pinned,
  onPin,
}: PreviewPanelProps) {
  const [device, setDevice] = useState<Device>("desk");
  const [zoom, setZoom] = useState(1);
  const [full, setFull] = useState(false);
  const activeRamp = rampByKey(ramp);
  const mobile = device === "mob";

  const rampVars =
    mode === "hc" ? {} : (activeRamp.preview[mode] as CSSProperties);
  const scope = {
    ...rampVars,
    "--ds-row-h": `${draft.rowHeight}px`,
    "--ds-cell-px": `${draft.cellPadding}px`,
    "--ds-table-size": `${draft.tableSize}px`,
    "--ds-radius": `${draft.radius}px`,
    "--ds-gap": `${draft.gap}px`,
    fontFamily: draft.fontFamily,
    lineHeight: draft.lineHeight,
  } as CSSProperties;

  const cycleZoom = () =>
    setZoom((current) => (current === 1 ? 0.75 : current === 0.75 ? 0.5 : 1));
  const cycleScreen = () => {
    const index = screens.findIndex((item) => item.key === screen);
    onScreen(screens[(index + 1) % screens.length].key);
  };

  return (
    <section
      className={cn(
        "flex flex-col overflow-hidden rounded-lg border border-border bg-card text-foreground shadow-sm",
        mode === "dark" && "dark",
        full ? "fixed inset-3 z-50" : "h-full min-h-[560px]",
        pinned && !full && "sticky top-2",
      )}
      data-theme={mode === "hc" ? "high-contrast" : undefined}
      style={scope}
    >
      <div className="flex flex-col gap-[9px] border-b border-border px-[14px] pb-[10px] pt-[11px]">
        <div className="flex items-center justify-between gap-[10px]">
          <div className="flex items-center gap-[9px]">
            <b className="text-sm font-extrabold text-foreground">معاينة حية</b>
            <span className="inline-flex h-[22px] items-center gap-[5px] rounded-full bg-success/10 px-2 text-xs font-extrabold text-success-text">
              <i className="h-1.5 w-1.5 rounded-full bg-current" />
              تتبع التعديلات
            </span>
          </div>
          <div className="flex items-center gap-[9px]">
            <button
              type="button"
              onClick={cycleScreen}
              className="text-xs font-bold text-primary-text hover:underline"
            >
              شوف ٣ أمثلة
            </button>
            <span className="h-5 w-px bg-border" />
            <button
              type="button"
              onClick={cycleZoom}
              className="flex h-7 items-center rounded-sm border border-border bg-surface-sunken/65 px-[9px] text-xs font-bold tabular-nums text-foreground"
            >
              <bdi dir="ltr">{Math.round(zoom * 100)}%</bdi>
            </button>
            <button
              type="button"
              onClick={() => setFull((current) => !current)}
              aria-label="ملء الشاشة"
              className="grid h-7 w-7 place-items-center rounded-sm border border-border bg-card text-muted-foreground"
            >
              <Maximize2 className="h-[13px] w-[13px]" />
            </button>
            <button
              type="button"
              onClick={() => onPin(!pinned)}
              aria-pressed={pinned}
              className={cn(
                "flex h-7 items-center gap-[5px] rounded-sm border px-[10px] text-xs font-bold",
                pinned
                  ? "border-primary/25 bg-primary-soft text-primary-text"
                  : "border-border bg-card ds-soft-label",
              )}
            >
              <Pin className="h-3 w-3" />
              تثبيت المعاينة
            </button>
          </div>
        </div>

        <div className="flex flex-nowrap items-center gap-[13px]">
          <div className="flex items-center gap-[7px]">
            <span className="whitespace-nowrap text-xs font-bold ds-soft-label">
              الشاشة
            </span>
            <Segmented
              options={screens}
              value={screen}
              onChange={(value) => onScreen(value)}
            />
          </div>
          <div className="flex items-center gap-[7px]">
            <span className="whitespace-nowrap text-xs font-bold ds-soft-label">
              الجهاز
            </span>
            <Segmented options={devices} value={device} onChange={setDevice} />
          </div>
          <span className="h-5 w-px shrink-0 bg-border" />
          <div className="flex items-center gap-[7px]">
            <span className="whitespace-nowrap text-xs font-bold ds-soft-label">
              معاينة الوضع
            </span>
            <Segmented
              options={modes}
              value={mode}
              onChange={(value) => onMode(value)}
            />
          </div>
        </div>
      </div>

      <div className="flex flex-1 justify-center overflow-hidden bg-surface-sunken/35 p-3">
        <div
          className={cn(
            "flex h-full flex-col overflow-hidden rounded-md border border-border bg-card shadow-sm",
            mobile ? "w-[360px]" : "w-full",
          )}
          style={{ transform: `scale(${zoom})`, transformOrigin: "top center" }}
        >
          {screen === "inv" ? <InvoiceScreen mobile={mobile} /> : null}
          {screen === "grid" ? <GridScreen mobile={mobile} /> : null}
          {screen === "dash" ? <DashScreen mobile={mobile} /> : null}
        </div>
      </div>
    </section>
  );
}

function Segmented<T extends string>({
  options,
  value,
  onChange,
}: {
  options: { key: T; label: string }[];
  value: T;
  onChange: (value: T) => void;
}) {
  return (
    <div className="flex gap-0.5 rounded-md border border-border bg-surface-sunken/65 p-0.5">
      {options.map((option) => {
        const active = option.key === value;
        return (
          <button
            key={option.key}
            type="button"
            aria-pressed={active}
            onClick={() => onChange(option.key)}
            className={cn(
              "flex h-[26px] items-center whitespace-nowrap rounded-sm px-[9px] text-xs font-bold",
              active
                ? "bg-primary text-primary-foreground"
                : "ds-soft-label hover:text-foreground",
            )}
          >
            {option.label}
          </button>
        );
      })}
    </div>
  );
}
