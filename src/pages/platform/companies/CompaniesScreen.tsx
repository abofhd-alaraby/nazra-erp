/**
 * شاشة الشركات في منصة نظرة — التصوّر المعتمد (٢٩ ديسمبر ٢٠٢٦).
 *
 * قراءة فقط في النسخة الأولى: مفيش أي زر بيكتب. أزرار الإنشاء والتعديل
 * والإيقاف والتجديد موجودة في مكانها التصميمي لكنها معطّلة، والسبب مكتوب
 * للمستخدم في الشريط فوق الجدول (والتفصيل التقني هنا في الكود):
 *
 *   - `provision_tenant()` بتاخد المالك من الجلسة، ومالك المنصة ممنوع بنيويًا
 *     يكون عضو في شركة (H01)، فمفيش مسار يخلّي المنصة تجهّز شركة لعميل.
 *   - الكتابة المباشرة على `tenants` / `user_tenants` مسحوبة من authenticated
 *     في H01، فزر «شركة جديدة» بمسار insert كان هيرمي خطأ.
 *
 * الشكل: كثافة بيانات عالية، صفر كروت KPI، أرقام لاتينية، حالة بلون + كلمة.
 */
import { useEffect, useMemo, useState } from "react";
import {
  Badge,
  Button,
  Input,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/ui";
import {
  AlertTriangle,
  Archive,
  ArrowUpDown,
  Building2,
  LogIn,
  LogOut,
  CheckCircle2,
  ChevronDown,
  ExternalLink,
  Pause,
  Pencil,
  Plus,
  RotateCw,
  Search,
  RefreshCw,
  Trash2,
  Users,
  Wrench,
  XCircle,
} from "@/ui/icons";
import { useNavigate } from "@/lib/router-compat";
import { CreateCompanyDialog } from "./CreateCompanyDialog";
import { EditCompanyDialog } from "./EditCompanyDialog";
import { DeleteCompanyDialog } from "./DeleteCompanyDialog";
import { supabase } from "@/integrations/supabase/client";
import { cn } from "@/lib/utils";
import {
  formatDate,
  planLabel,
  subscriptionTone,
  SUBSCRIPTION_LABEL,
  type CompanyRow,
  type SubscriptionState,
} from "./types";

export interface CompaniesScreenProps {
  rows: CompanyRow[];
  loading?: boolean;
  error?: string | null;
  /** مسار الديمو: بيظهر تنبيه إن البيانات تجريبية */
  demo?: boolean;
  /** بعد تجهيز شركة جديدة — الشاشة الحقيقية بتعيد القراءة */
  onCreated?: () => void;
}

const STATE_FILTERS: { key: SubscriptionState | "all"; label: string }[] = [
  { key: "all", label: "الكل" },
  { key: "active", label: "نشطة" },
  { key: "trial", label: "تجريبية" },
  { key: "grace", label: "سماح" },
  { key: "readonly", label: "قراءة فقط" },
  { key: "suspended", label: "موقوفة" },
];

export function CompaniesScreen({
  rows,
  loading = false,
  error = null,
  demo = false,
  onCreated,
}: CompaniesScreenProps) {
  const navigate = useNavigate();
  const [query, setQuery] = useState("");
  const [plan, setPlan] = useState("all");
  const [state, setState] = useState<SubscriptionState | "all">("all");
  const [createOpen, setCreateOpen] = useState(false);
  const [editTarget, setEditTarget] = useState<CompanyRow | null>(null);
  const [deleteTarget, setDeleteTarget] = useState<CompanyRow | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [showArchived, setShowArchived] = useState(false);
  const [session, setSession] = useState<{
    tenant_id: string;
    company: string;
    expires_at: string;
  } | null>(null);
  const [nowTick, setNowTick] = useState(Date.now());

  // جلسة المنصة الحالية (لو مالك المنصة داخل شركة) + عدّاد بلا تجديد صامت
  useEffect(() => {
    if (demo) return;
    void supabase
      .rpc("platform_acting_session" as never)
      .then(({ data }) =>
        setSession((data as unknown as typeof session) ?? null),
      );
    const timer = window.setInterval(() => setNowTick(Date.now()), 30_000);
    return () => window.clearInterval(timer);
  }, [demo]);

  const sessionMinutes = session
    ? Math.max(
        0,
        Math.ceil((new Date(session.expires_at).getTime() - nowTick) / 60_000),
      )
    : 0;

  async function setSubscription(
    row: CompanyRow,
    status: "active" | "suspended",
    paidUntil?: string,
  ) {
    setBusyId(row.id);
    await supabase.rpc(
      "platform_set_subscription" as never,
      {
        _tenant_id: row.id,
        _status: status,
        _paid_until: paidUntil ?? null,
        _note: null,
      } as never,
    );
    setBusyId(null);
    onCreated?.();
  }

  function renew(row: CompanyRow) {
    const base = new Date();
    base.setFullYear(base.getFullYear() + 1);
    void setSubscription(row, "active", base.toISOString());
  }

  async function enterCompany(row: CompanyRow) {
    setBusyId(row.id);
    const { data } = await supabase.rpc(
      "platform_enter_tenant" as never,
      { _tenant_id: row.id } as never,
    );
    setBusyId(null);
    if (data) {
      setSession(data as unknown as typeof session);
      navigate("/dashboard");
    }
  }

  async function leaveCompany() {
    await supabase.rpc("platform_leave_tenant" as never);
    setSession(null);
    navigate("/platform/companies");
  }

  const plans = useMemo(() => {
    const set = new Map<string, number>();
    for (const r of rows) set.set(r.planTier, (set.get(r.planTier) ?? 0) + 1);
    return Array.from(set.entries());
  }, [rows]);

  const counts = useMemo(() => {
    const base: Record<string, number> = { all: rows.length };
    for (const r of rows)
      base[r.subscription] = (base[r.subscription] ?? 0) + 1;
    return base;
  }, [rows]);

  const notProvisioned = useMemo(
    () =>
      rows.filter(
        (r) => r.provisioning === "incomplete" || r.provisioning === "failed",
      ).length,
    [rows],
  );

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    return rows.filter((r) => {
      const archived = Boolean(r.archivedAt);
      if (!showArchived && archived) return false;
      if (state !== "all" && r.subscription !== state) return false;
      if (plan !== "all" && r.planTier !== plan) return false;
      if (!q) return true;
      return (
        r.name.toLowerCase().includes(q) || r.slug.toLowerCase().includes(q)
      );
    });
  }, [rows, query, plan, state, showArchived]);

  return (
    <div className="flex min-h-0 flex-col gap-3 p-5">
      {/* العنوان */}
      <div className="flex items-center gap-2">
        <h1 className="text-xl font-bold tracking-tight text-foreground">
          الشركات
        </h1>
        <span className="rounded-md border border-border bg-card px-2 py-0.5 text-2xs font-semibold text-muted-foreground">
          {rows.length} شركة
        </span>
        <div className="ms-auto flex items-center gap-2">
          <Button
            variant="outline"
            size="sm"
            disabled
            title="التحديث هيتفتح مع مسار القراءة الحقيقي"
          >
            <RotateCw className="size-4" aria-hidden />
            تحديث
          </Button>
          {/* مسار المنصة: platform_provision_tenant_for_owner (H02) */}
          <Button size="sm" onClick={() => setCreateOpen(true)}>
            <Plus className="size-4" aria-hidden />
            شركة جديدة
          </Button>
        </div>
      </div>

      {session && (
        <div className="flex items-center gap-2 rounded-lg border border-primary/30 bg-primary/5 px-3 py-2 text-2xs font-semibold text-foreground">
          <LogIn className="size-3.5 text-primary" aria-hidden />
          إنت جوه شركة <b className="font-bold">{session.company}</b> بصلاحية
          مالك المنصة.
          <span className="text-muted-foreground">
            الجلسة بتقفل بعد {sessionMinutes} دقيقة، ومفيش تجديد صامت.
          </span>
          <Button
            variant="outline"
            size="sm"
            className="ms-auto h-7"
            onClick={() => void leaveCompany()}
          >
            <LogOut className="size-3.5" aria-hidden />
            راجع للمنصة
          </Button>
        </div>
      )}

      {demo && (
        <div className="rounded-md border border-warning/40 bg-warning/10 px-3 py-2 text-2xs font-semibold text-warning">
          بيانات تجريبية — اللقطة من مسار ديمو، مش من الباك اند الحقيقي.
        </div>
      )}

      {/* الشريط */}
      <div className="flex flex-wrap items-center gap-2 rounded-lg border border-border bg-card px-3 py-2">
        <div className="relative w-72">
          <Search
            className="pointer-events-none absolute end-2.5 top-1/2 size-4 -translate-y-1/2 text-muted-foreground"
            aria-hidden
          />
          <Input
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="ابحث باسم الشركة أو النطاق الفرعي…"
            className="h-8 pe-8 text-xs"
            aria-label="بحث في الشركات"
          />
        </div>

        <label className="flex items-center gap-1.5 rounded-md border border-border px-2 py-1.5 text-2xs font-semibold text-foreground">
          <span className="text-muted-foreground">الخطة:</span>
          <select
            value={plan}
            onChange={(e) => setPlan(e.target.value)}
            className="bg-transparent text-2xs font-semibold text-foreground outline-none"
            aria-label="فلتر الخطة"
          >
            <option value="all">كل الخطط</option>
            {plans.map(([tier, n]) => (
              <option key={tier} value={tier}>
                {planLabel(tier)} ({n})
              </option>
            ))}
          </select>
          <ChevronDown className="size-3 text-muted-foreground" aria-hidden />
        </label>

        <div className="flex flex-wrap items-center gap-1.5">
          {STATE_FILTERS.map((f) => {
            const n = counts[f.key] ?? 0;
            const on = state === f.key;
            return (
              <button
                key={f.key}
                type="button"
                onClick={() => setState(f.key)}
                className={cn(
                  "inline-flex h-7 items-center gap-1.5 rounded-full border px-2.5 text-2xs font-semibold transition-colors",
                  on
                    ? "border-foreground bg-foreground text-background"
                    : "border-border bg-card text-foreground hover:bg-accent",
                )}
              >
                {f.label}
                <span
                  className={cn(
                    "text-3xs font-bold",
                    on ? "text-background/70" : "text-muted-foreground",
                  )}
                >
                  {n}
                </span>
              </button>
            );
          })}
          <button
            type="button"
            onClick={() => setShowArchived((v) => !v)}
            className={cn(
              "inline-flex h-7 items-center gap-1.5 rounded-full border px-2.5 text-2xs font-semibold transition-colors",
              showArchived
                ? "border-foreground bg-foreground text-background"
                : "border-border bg-card text-foreground hover:bg-accent",
            )}
          >
            <Archive className="size-3" aria-hidden />
            المؤرشفة
            <span
              className={cn(
                "text-3xs font-bold",
                showArchived ? "text-background/70" : "text-muted-foreground",
              )}
            >
              {rows.filter((r) => r.archivedAt).length}
            </span>
          </button>

          {notProvisioned > 0 && (
            <span className="inline-flex h-7 items-center gap-1.5 rounded-full border border-warning/40 bg-warning/10 px-2.5 text-2xs font-semibold text-warning">
              <AlertTriangle className="size-3" aria-hidden />
              ناقصة التجهيز
              <span className="text-3xs font-bold">{notProvisioned}</span>
            </span>
          )}
        </div>
      </div>

      {/* الجدول */}
      <div className="flex min-h-0 flex-1 flex-col overflow-hidden rounded-lg border border-border bg-card">
        <div className="flex items-center gap-1.5 border-b border-border bg-muted/40 px-3 py-1.5 text-3xs font-semibold text-muted-foreground">
          <span
            className="inline-block size-1.5 rounded-full bg-muted-foreground/50"
            aria-hidden
          />
          كل حركة من هنا بتتسجل في سجل المنصة: مين، وأنهي شركة، وإيه اللي حصل.
        </div>

        <div className="min-h-0 flex-1 overflow-auto">
          <Table className="text-xs">
            <TableHeader className="sticky top-0 z-10 bg-muted/60">
              <TableRow className="hover:bg-transparent">
                <TableHead className="h-9 w-8 ps-3" />
                <TableHead className="h-9 text-2xs font-bold">
                  اسم الشركة
                </TableHead>
                <TableHead className="h-9 text-2xs font-bold">
                  النطاق الفرعي
                </TableHead>
                <TableHead className="h-9 text-2xs font-bold">الخطة</TableHead>
                <TableHead className="h-9 text-2xs font-bold">
                  حالة الاشتراك
                </TableHead>
                <TableHead className="h-9 text-2xs font-bold">
                  حالة التجهيز
                </TableHead>
                <TableHead className="h-9 text-center text-2xs font-bold">
                  المستخدمون
                </TableHead>
                <TableHead className="h-9 text-2xs font-bold">
                  <span className="inline-flex items-center gap-1">
                    تاريخ الإنشاء
                    <ArrowUpDown
                      className="size-3 text-muted-foreground"
                      aria-hidden
                    />
                  </span>
                </TableHead>
                <TableHead className="h-9 pe-3 text-start text-2xs font-bold">
                  الإجراءات
                </TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {loading &&
                Array.from({ length: 6 }).map((_, i) => (
                  <TableRow key={`sk-${i}`}>
                    <TableCell colSpan={10} className="h-11">
                      <div className="flex items-center gap-3">
                        <div className="size-6 animate-pulse rounded-md bg-muted" />
                        <div className="h-2.5 w-40 animate-pulse rounded bg-muted" />
                        <div className="h-2.5 w-24 animate-pulse rounded bg-muted" />
                        <div className="h-2.5 w-16 animate-pulse rounded bg-muted" />
                      </div>
                    </TableCell>
                  </TableRow>
                ))}

              {!loading && error && (
                <TableRow>
                  <TableCell colSpan={10} className="h-40 text-center">
                    <div className="flex flex-col items-center gap-1 text-xs text-destructive">
                      <XCircle className="size-5" aria-hidden />
                      {error}
                    </div>
                  </TableCell>
                </TableRow>
              )}

              {!loading && !error && filtered.length === 0 && (
                <TableRow>
                  <TableCell colSpan={10} className="h-56 text-center">
                    <div className="flex flex-col items-center gap-1.5">
                      <span className="flex size-10 items-center justify-center rounded-xl bg-muted text-muted-foreground">
                        <Building2 className="size-5" aria-hidden />
                      </span>
                      <span className="text-sm font-bold text-foreground">
                        {rows.length === 0
                          ? "مفيش شركات لسه"
                          : "مفيش شركات مطابقة"}
                      </span>
                      <span className="max-w-sm text-2xs leading-relaxed text-muted-foreground">
                        {rows.length === 0
                          ? "أول شركة تتضاف هتظهر هنا بحالة اشتراكها وحالة تجهيزها."
                          : "جرّب تغيّر الفلتر أو تمسح البحث."}
                      </span>
                    </div>
                  </TableCell>
                </TableRow>
              )}

              {!loading &&
                !error &&
                filtered.map((r) => (
                  <TableRow key={r.id} className="h-11 hover:bg-accent/40">
                    <TableCell className="ps-3">
                      <span
                        className="block size-3.5 rounded-sm border-[1.5px] border-input bg-background"
                        aria-hidden
                      />
                    </TableCell>

                    <TableCell>
                      <div className="flex items-center gap-2">
                        <span className="flex size-7 shrink-0 items-center justify-center rounded-lg bg-muted text-3xs font-extrabold text-muted-foreground">
                          {r.name.slice(0, 2)}
                        </span>
                        <span className="truncate text-xs font-bold text-foreground">
                          {r.name}
                        </span>
                      </div>
                    </TableCell>

                    <TableCell className="whitespace-nowrap text-2xs font-semibold text-foreground">
                      {r.slug}
                    </TableCell>

                    <TableCell>
                      <span className="inline-flex rounded-md border border-border bg-muted/60 px-1.5 py-0.5 text-3xs font-bold text-foreground">
                        {planLabel(r.planTier)}
                      </span>
                    </TableCell>

                    <TableCell>
                      {r.archivedAt ? (
                        <Badge
                          tone="neutral"
                          className="gap-1 px-2 py-0 text-3xs"
                        >
                          <Archive className="size-2.5" aria-hidden />
                          مؤرشفة
                        </Badge>
                      ) : (
                        <span className="inline-flex items-center gap-1.5 whitespace-nowrap">
                          <Badge
                            tone={subscriptionTone(r.subscription)}
                            className="gap-1 px-2 py-0 text-3xs"
                          >
                            <span
                              className="size-1.5 rounded-full bg-current"
                              aria-hidden
                            />
                            {SUBSCRIPTION_LABEL[r.subscription]}
                          </Badge>
                          {r.subscription === "trial" &&
                            r.trialDaysLeft !== null && (
                              <span className="text-3xs font-semibold text-muted-foreground">
                                · {r.trialDaysLeft} أيام
                              </span>
                            )}
                        </span>
                      )}
                    </TableCell>

                    <TableCell>
                      <ProvisioningCell row={r} />
                    </TableCell>

                    <TableCell className="text-center">
                      {r.userCount === null ? (
                        <span className="text-2xs font-semibold text-muted-foreground">
                          —
                        </span>
                      ) : (
                        <span className="inline-flex items-center gap-1 text-2xs">
                          <Users
                            className="size-3 text-muted-foreground"
                            aria-hidden
                          />
                          <b className="font-bold text-foreground">
                            {r.userCount}
                          </b>
                          <span className="font-semibold text-muted-foreground">
                            / —
                          </span>
                        </span>
                      )}
                    </TableCell>

                    <TableCell className="whitespace-nowrap text-2xs text-foreground">
                      {formatDate(r.createdAt)}
                    </TableCell>

                    <TableCell>
                      <div className="flex items-center gap-0.5">
                        <Button
                          size="sm"
                          variant="ghost"
                          className="size-6 p-0"
                          title="فتح"
                          aria-label="فتح"
                          onClick={() => navigate(`/platform/tenants/${r.id}`)}
                        >
                          <ExternalLink className="size-3.5" aria-hidden />
                        </Button>
                        <Button
                          size="sm"
                          variant="ghost"
                          className="size-6 p-0"
                          title="ادخل الشركة"
                          aria-label="ادخل الشركة"
                          onClick={() => void enterCompany(r)}
                        >
                          <LogIn className="size-3.5" aria-hidden />
                        </Button>
                        <Button
                          size="sm"
                          variant="ghost"
                          className="size-6 p-0"
                          title="تعديل"
                          aria-label="تعديل"
                          onClick={() => setEditTarget(r)}
                        >
                          <Pencil className="size-3.5" aria-hidden />
                        </Button>
                        {r.archivedAt ? (
                          <Button
                            size="sm"
                            variant="ghost"
                            className="size-6 p-0"
                            title="إرجاع"
                            aria-label="إرجاع"
                            onClick={() => void setSubscription(r, "active")}
                          >
                            <RotateCw className="size-3.5" aria-hidden />
                          </Button>
                        ) : (
                          <>
                            <Button
                              size="sm"
                              variant="ghost"
                              className="size-6 p-0"
                              disabled={busyId === r.id}
                              title={
                                r.subscription === "suspended"
                                  ? "تفعيل"
                                  : "إيقاف"
                              }
                              aria-label={
                                r.subscription === "suspended"
                                  ? "تفعيل"
                                  : "إيقاف"
                              }
                              onClick={() =>
                                void setSubscription(
                                  r,
                                  r.subscription === "suspended"
                                    ? "active"
                                    : "suspended",
                                )
                              }
                            >
                              {r.subscription === "suspended" ? (
                                <RotateCw className="size-3.5" aria-hidden />
                              ) : (
                                <Pause className="size-3.5" aria-hidden />
                              )}
                            </Button>
                            <Button
                              size="sm"
                              variant="ghost"
                              className="size-6 p-0"
                              disabled={busyId === r.id}
                              title="تجديد سنة"
                              aria-label="تجديد سنة"
                              onClick={() => renew(r)}
                            >
                              <RefreshCw className="size-3.5" aria-hidden />
                            </Button>
                          </>
                        )}
                        <span className="mx-1 h-4 w-px bg-border" aria-hidden />
                        <Button
                          size="sm"
                          variant="ghost"
                          className="size-6 p-0 text-destructive/70"
                          title="أرشفة"
                          aria-label="أرشفة"
                          onClick={() => setDeleteTarget(r)}
                        >
                          <Trash2 className="size-3.5" aria-hidden />
                        </Button>
                      </div>
                    </TableCell>
                  </TableRow>
                ))}
            </TableBody>
          </Table>
        </div>

        <div className="flex items-center gap-2 border-t border-border px-3 py-2 text-2xs text-muted-foreground">
          <span>
            عرض <b className="font-bold text-foreground">{filtered.length}</b>{" "}
            من <b className="font-bold text-foreground">{rows.length}</b> شركة
          </span>
          {notProvisioned > 0 && (
            <span>· {notProvisioned} شركات ناقصة التجهيز</span>
          )}
          <span className="ms-auto flex items-center gap-1">
            <span className="rounded-md border border-border px-2 py-0.5">
              10
            </span>
            <ChevronDown className="size-3" aria-hidden />
          </span>
        </div>
      </div>

      <EditCompanyDialog
        company={editTarget}
        onOpenChange={(o) => !o && setEditTarget(null)}
        onSaved={onCreated}
      />
      <DeleteCompanyDialog
        company={deleteTarget}
        onOpenChange={(o) => !o && setDeleteTarget(null)}
        onDone={onCreated}
      />

      <CreateCompanyDialog
        open={createOpen}
        onOpenChange={setCreateOpen}
        onCreated={() => {
          setCreateOpen(false);
          onCreated?.();
        }}
      />
    </div>
  );
}

function ProvisioningCell({ row }: { row: CompanyRow }) {
  if (row.provisioning === "complete") {
    return (
      <span className="inline-flex items-center gap-1.5 text-2xs font-semibold text-muted-foreground">
        <CheckCircle2 className="size-3.5 text-success" aria-hidden />
        مكتمل
      </span>
    );
  }

  const failed = row.provisioning === "failed";
  return (
    <div className="flex flex-col items-start gap-0.5">
      <span className="inline-flex items-center gap-1 whitespace-nowrap text-3xs">
        {failed ? (
          <XCircle className="size-3.5 text-destructive" aria-hidden />
        ) : (
          <AlertTriangle className="size-3.5 text-warning" aria-hidden />
        )}
        <b
          className={cn(
            "font-bold",
            failed ? "text-destructive" : "text-warning",
          )}
        >
          {failed ? "فاشل:" : "ناقص:"}
        </b>
        <span className="font-medium text-foreground">
          {row.provisioningMissing.join("، ") || "غير معروف"}
        </span>
      </span>
      {/* المسار اللي بيكمّل التجهيز لسه مش موجود من المنصة — الزر معطّل ومكتوب السبب */}
      <Button
        variant="outline"
        size="sm"
        disabled
        title="إكمال التجهيز لسه مش متاح من هنا"
        className="h-5 gap-1 px-1.5 text-3xs"
      >
        <Wrench className="size-2.5" aria-hidden />
        أكمل التجهيز
      </Button>
    </div>
  );
}

export default CompaniesScreen;
