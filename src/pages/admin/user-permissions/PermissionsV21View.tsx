import {
  useEffect,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent,
  type ReactNode,
} from "react";
import {
  SECTIONS,
  SECTION_LABEL,
  type SectionKey,
} from "@/lib/permissions/sections";
import {
  GROUP_ORDER,
  countRows,
  type CatalogItem,
} from "@/lib/permissions/featureCatalog";
import { tablesAr } from "@/lib/permissions/enforcementMap";
import { useV21Draft, type V21Raw } from "./useV21Draft";
import "./user-permissions-v21.css";
import LimitsPanel, { type LimitsPayload, type LimitsView } from "./LimitsPanel";

export interface V21Props {
  status: "ready" | "loading" | "error";
  errorMessage?: string;
  userName: string;
  roleName: string;
  isSystemRole: boolean;
  isAdminUser: boolean;
  templates: Array<{ id: string; name: string }>;
  raw: V21Raw;
  /** the catalog or a permission table could not be read: every control is disabled and shows "غير معرّف" */
  unknown: boolean;
  saving: boolean;
  onSavePermissions: (d: {
    matrix: Record<string, Record<string, boolean | null>>;
    features: Record<string, boolean | null>;
  }) => void;
  onSaveApprovals: (changes: Record<string, boolean | null>) => void;
  onLoadTemplate: (id: string) => Promise<{
    sections: Record<
      string,
      Partial<Record<"view" | "create" | "edit" | "delete", boolean | null>>
    >;
    items: Record<string, boolean>;
  } | null>;
  /** per-user financial ceilings; undefined = the panel is not wired */
  limits?: LimitsView | null;
  limitsStatus?: "ready" | "loading" | "error" | "unavailable";
  limitsSaving?: boolean;
  /** what the database said when it refused the last ceilings save */
  limitsError?: string | null;
  /** only the ceilings the user changed; an absent key is left untouched by the RPC */
  onSaveLimits?: (v: LimitsPayload) => void;
  /** initial UI state, used by the visual harness */
  initialSelected?: SectionKey | "approval" | "limits";
  initialTemplatesOpen?: boolean;
  initialCollapsedAll?: boolean;
}

const act = (fn: () => void) => ({
  role: "button" as const,
  tabIndex: 0,
  onClick: fn,
  onKeyDown: (e: KeyboardEvent) => {
    if (e.key === "Enter" || e.key === " ") {
      e.preventDefault();
      fn();
    }
  },
});

function Switch({
  on,
  mix,
  locked,
  label,
  unk,
  onChange,
}: {
  unk?: boolean;
  on: boolean;
  mix?: boolean;
  locked?: boolean;
  label: string;
  onChange?: () => void;
}) {
  const cls = [
    "sw",
    on && !unk ? "on" : "",
    mix ? "mix" : "",
    locked || unk ? "lockd" : "",
    unk ? "unk" : "",
  ]
    .filter(Boolean)
    .join(" ");
  return (
    <span
      className={cls}
      role="switch"
      aria-checked={mix || unk ? "mixed" : on}
      aria-disabled={locked || undefined}
      aria-label={unk ? `${label}: غير معرّف` : label}
      tabIndex={locked ? -1 : 0}
      onClick={locked ? undefined : onChange}
      onKeyDown={(e) => {
        if (!locked && (e.key === " " || e.key === "Enter")) {
          e.preventDefault();
          onChange?.();
        }
      }}
    >
      <i />
    </span>
  );
}

const Mag = () => (
  <svg className="mg" viewBox="0 0 24 24">
    <circle cx="11" cy="11" r="7" />
    <path d="M20 20l-4-4" />
  </svg>
);
const Bi = ({ d }: { d: string }) => (
  <svg className="bi" viewBox="0 0 24 24">
    <path d={d} />
  </svg>
);

type Filter = "all" | "on" | "off" | "sensitive";

export default function PermissionsV21View(p: V21Props) {
  const m = useV21Draft(p.raw, p.isAdminUser);
  const [selected, setSelected] = useState<SectionKey | "approval" | "limits">(
    p.initialSelected ?? "invoices",
  );
  const [search, setSearch] = useState("");

  // the placeholder has to fit the field instead of getting cut: the phone box is 132px wide, so it
  // gets a short label, and the wide layout keeps the descriptive one. 480px is the CSS breakpoint.
  const [isPhone, setIsPhone] = useState(
    () => typeof window !== "undefined" && window.matchMedia("(max-width: 480px)").matches,
  );
  useEffect(() => {
    const mq = window.matchMedia("(max-width: 480px)");
    const on = () => setIsPhone(mq.matches);
    mq.addEventListener("change", on);
    return () => mq.removeEventListener("change", on);
  }, []);
  const [filter, setFilter] = useState<Filter>("all");
  const [tplOpen, setTplOpen] = useState(Boolean(p.initialTemplatesOpen));
  const [open, setOpen] = useState<Record<string, boolean>>(() => {
    if (p.initialCollapsedAll) return {};
    const g = GROUP_ORDER.find(
      (x) =>
        selected !== "approval" && x.sections.includes(selected as SectionKey),
    );
    return { admin: true, ...(g ? { [g.id]: true } : { finance: true }) };
  });

  const locked = p.isAdminUser || p.unknown;
  const apprOff = p.unknown;
  const DOC_TYPES = m.docs;
  const DOC_BY_SECTION = m.docBySection;
  const pageItems = (s: SectionKey): CatalogItem[] => m.all[s] ?? [];

  // One counter for the whole screen (countRows): the rows the section shows and how many of them are
  // granted. Every "X من Y" below — the section row, the group row, the card header, the filters, the row
  // under the table and the user card — reads this pair, so no number is computed by a second formula.
  const itemById = new Map<string, CatalogItem>();
  SECTIONS.forEach((s) =>
    pageItems(s.key).forEach((i) => itemById.set(i.id, i)),
  );
  const isOn = (id: string) => {
    const it = itemById.get(id);
    return it ? m.effective(it) : Boolean(m.approvals[id]);
  };
  const rowsOf = (s: SectionKey) =>
    countRows(pageItems(s), DOC_BY_SECTION[s], isOn);
  const groupRows = (sections: SectionKey[]) =>
    sections.reduce(
      (a, s) => {
        const c = rowsOf(s);
        return { on: a.on + c.on, total: a.total + c.total };
      },
      { on: 0, total: 0 },
    );
  const total = groupRows(SECTIONS.map((s) => s.key));
  const diffCount = SECTIONS.reduce(
    (a, s) => a + pageItems(s.key).filter(m.differs).length,
    0,
  );
  const apprGranted = DOC_TYPES.filter((d) => m.approvals[d.key]).length;

  const disabledFor = (_it: CatalogItem) => locked;

  const bulk = (kind: "open" | "close" | "view" | "reset") => {
    const all = SECTIONS.flatMap((s) => pageItems(s.key));
    if (kind === "open") m.setMany(all, () => true);
    if (kind === "close") m.setMany(all, () => false);
    if (kind === "view")
      m.setMany(all, (i) => i.kind === "action" && i.key === "view");
    if (kind === "reset") m.setMany(all, () => null);
  };

  const needle = search.trim();
  const matches = (i: CatalogItem) =>
    !needle || i.label.includes(needle) || i.desc.includes(needle);
  const passes = (i: CatalogItem) => {
    if (!matches(i)) return false;
    if (filter === "on") return m.effective(i);
    if (filter === "off") return !m.effective(i);
    if (filter === "sensitive") return i.group === "sensitive";
    return true;
  };

  const initials = useMemo(
    () =>
      p.userName
        .split(/\s+/)
        .slice(0, 2)
        .map((w) => w[0])
        .join(" "),
    [p.userName],
  );

  // the two horizontal strips at 390 show a fade only on the side that still has hidden content,
  // so a cut card or chip reads as "there is more" and never as a broken number
  const spRef = useRef<HTMLDivElement | null>(null);
  const sbRef = useRef<HTMLDivElement | null>(null);
  const [edge, setEdge] = useState<{ strip: string; filters: string }>({
    strip: "",
    filters: "",
  });
  useEffect(() => {
    const watch = (el: HTMLDivElement | null, key: "strip" | "filters") => {
      if (!el) return () => {};
      const upd = () => {
        const max = el.scrollWidth - el.clientWidth;
        const pos = Math.abs(el.scrollLeft);
        // the strip rests 12px in because of its own padding and snap, and that is not hidden content
        const more = [pos > 16 ? "start" : "", max - pos > 16 ? "end" : ""]
          .filter(Boolean)
          .join(" ");
        if (more) el.dataset.more = more;
        else delete el.dataset.more;
        setEdge((e) => (e[key] === more ? e : { ...e, [key]: more }));
      };
      upd();
      el.addEventListener("scroll", upd, { passive: true });
      const ro = new ResizeObserver(upd);
      ro.observe(el);
      return () => {
        el.removeEventListener("scroll", upd);
        ro.disconnect();
      };
    };
    const a = watch(spRef.current, "strip");
    const b = watch(sbRef.current, "filters");
    return () => {
      a();
      b();
    };
  }, [p.status]);

  if (p.status === "loading") {
    return (
      <div className="pv21" dir="rtl">
        <div
          className="card"
          style={{ padding: 48, textAlign: "center", color: "var(--mut)" }}
          role="status"
        >
          جارٍ تحميل الصلاحيات...
        </div>
      </div>
    );
  }
  if (p.status === "error") {
    return (
      <div className="pv21" dir="rtl">
        <div
          className="card"
          style={{ padding: 48, textAlign: "center", color: "#b91c1c" }}
          role="alert"
        >
          غير معرّف: تعذّر تحميل الصلاحيات
          {p.errorMessage ? `: ${p.errorMessage}` : ""}
        </div>
      </div>
    );
  }

  const isApproval = selected === "approval";
  const isLimits = selected === "limits";
  const limitsOn = p.limits
    ? [p.limits.invoice.override, p.limits.credit.override, p.limits.discount.override]
        .filter((v) => v !== null).length
    : 0;
  // the ceilings migration is not applied on this database: say so instead of showing "0 من 3"
  const limitsOff = (p.limitsStatus ?? "") === "unavailable";
  const sec = isApproval || isLimits ? null : (selected as SectionKey);
  const items = sec ? pageItems(sec) : [];
  const shown = items.filter(passes);
  const docOf = sec ? DOC_BY_SECTION[sec] : undefined;
  const apprOn = docOf && m.approvals[docOf] ? 1 : 0;
  // header, filters and the row under the table all take this one pair
  const secRows = sec ? rowsOf(sec) : { on: 0, total: 0 };
  const onCount = secRows.on;
  const rowTotal = secRows.total;

  const basic = shown.filter((i) => i.group === "basic");
  const extras = shown.filter((i) => i.group === "extra");
  const sens = shown.filter((i) => i.group === "sensitive");
  const hasApprovalRow =
    Boolean(docOf) &&
    matches({
      label: "الاعتماد",
      desc: "بيتحدد من قسم اعتماد المستندات",
    } as CatalogItem) &&
    (filter === "all" ||
      (filter === "on" && apprOn === 1) ||
      (filter === "off" && apprOn === 0));
  const sensAll = items.filter((i) => i.group === "sensitive");

  const Row = ({ it }: { it: CatalogItem }) => (
    <div className={`ur${it.danger ? " dng" : ""}`}>
      <div className="ut">
        <b>
          {it.label}
          {m.differs(it) && <b className="cd" />}
        </b>
        <span>{it.desc}</span>
      </div>
      {it.danger && (
        <em className="tg rd" title="صلاحية على بيانات مالية حساسة">▲ حساس</em>
      )}
      <Switch
        unk={p.unknown}
        on={m.effective(it)}
        locked={disabledFor(it)}
        label={it.label}
        onChange={() => m.toggle(it)}
      />
    </div>
  );

  const docRows = DOC_TYPES.filter(
    (d) => !needle || d.name.includes(needle) || d.desc.includes(needle),
  ).filter((d) =>
    filter === "on"
      ? m.approvals[d.key]
      : filter === "off"
        ? !m.approvals[d.key]
        : true,
  );

  const fmtDate = (iso?: string) =>
    iso
      ? new Date(iso).toLocaleDateString("ar-EG-u-nu-latn", {
          day: "numeric",
          month: "long",
          year: "numeric",
        })
      : "";

  const segs: Array<[Filter, string, number]> = isApproval
    ? [
        ["all", "الكل", DOC_TYPES.length],
        ["on", "مفعّل", apprGranted],
        ["off", "غير مفعّل", DOC_TYPES.length - apprGranted],
      ]
    : [
        ["all", "الكل", rowTotal],
        ["on", "مفعّل", onCount],
        ["off", "غير مفعّل", rowTotal - onCount],
        ["sensitive", "حساس", sensAll.length],
      ];
  const visibleCount = isApproval
    ? docRows.length
    : shown.length + (hasApprovalRow ? 1 : 0);
  const totalCount = isApproval ? DOC_TYPES.length : rowTotal;

  const pageSwitch = (s: SectionKey, v: boolean) =>
    m.setMany(pageItems(s), () => v);

  return (
    <div className="pv21" dir="rtl" data-testid="permissions-v21">
      <div className="card uc2">
        <div className="u1">
          <div className="ava">{initials}</div>
          <span className="un">{p.userName}</span>
          <span className="badge">{p.roleName}</span>
          <div className="st2">
            <div className="s2">
              <b>{total.on}</b>
              <span>من {total.total} صلاحية</span>
            </div>
            <div className="s2 df">
              <b>{diffCount}</b>
              <span>مختلفة عن قالب الدور</span>
            </div>
            <div className="s2 ap2">
              <b>{apprGranted}</b>
              <span>اعتماد مضاف · يُحفظ لوحده</span>
            </div>
          </div>
        </div>
        <div className="u2">
          <span className="rl">الدور</span>
          <span className="rs2">
            <i className="dot" />
            {p.roleName}
            <u>⌄</u>
          </span>
          {p.isSystemRole && <em className="lk">نظامي</em>}
          <span
            className="tpb"
            {...act(() => setTplOpen((v) => !v))}
            aria-expanded={tplOpen}
          >
            قوالب جاهزة<u>⌄</u>
          </span>
          <span className="sp2" />
          <span className="bgl">تحكم في الصفحة كاملة</span>
          <div className="bg">
            <span className="bgi" {...act(() => !locked && bulk("open"))}>
              <Bi d="M5 12l5 5L20 7" />
              تفعيل الكل
            </span>
            <span className="bgi" {...act(() => !locked && bulk("close"))}>
              <Bi d="M6 6l12 12M18 6L6 18" />
              تعطيل الكل
            </span>
            <span className="bgi" {...act(() => !locked && bulk("view"))}>
              <Bi d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 9a3 3 0 100 6 3 3 0 000-6" />
              عرض فقط
            </span>
            <span className="bgi" {...act(() => !locked && bulk("reset"))}>
              <Bi d="M4 4v6h6M4 10a8 8 0 1 1-1 5" />
              إعادة للقالب
            </span>
          </div>
          <span className="inf" title="مش بيلمس اعتماد الشخص">
            i
          </span>
        </div>
        {tplOpen && (
          <div className="tplslide" role="listbox" aria-label="قوالب جاهزة">
            {p.templates.length === 0 && (
              <span className="tplempty">لا توجد قوالب</span>
            )}
            {p.templates.map((t) => (
              <span
                key={t.id}
                className="tplitem"
                {...act(async () => {
                  const tpl = await p.onLoadTemplate(t.id);
                  if (tpl) m.loadTemplate(tpl);
                  setTplOpen(false);
                })}
              >
                {t.name}
              </span>
            ))}
          </div>
        )}
      </div>

      {p.unknown && (
        <div
          className="tg rd"
          role="alert"
          style={{
            display: "block",
            margin: "0 0 12px",
            whiteSpace: "normal",
            padding: "10px 14px",
          }}
          data-testid="permissions-unknown"
        >
          غير معرّف: تعذّر تحديد قائمة الصلاحيات من قاعدة البيانات، لذلك كل
          الأزرار مقفولة والحفظ متوقف.
        </div>
      )}
      <div className="cols">
        <div className="card sp">
          <div className="sph">
            <b>الأقسام</b>
            <span
              className="xa"
              {...act(() =>
                setOpen(
                  Object.values(open).every(Boolean) &&
                    Object.keys(open).length === GROUP_ORDER.length
                    ? {}
                    : Object.fromEntries(GROUP_ORDER.map((g) => [g.id, true])),
                ),
              )}
            >
              توسيع الكل
            </span>
            <span>
              {GROUP_ORDER.length} مجموعات · {SECTIONS.length} صفحة
            </span>
          </div>
          <div className="lgd">
            <span>
              <i className="k on" />
              مفعّل
            </span>
            <span>
              <i className="k mx" />
              جزئي
            </span>
            <span>
              <i className="k of" />
              غير مفعّل
            </span>
          </div>
          {/* the sections list; a plain block on desktop, one horizontal strip on a phone */}
          <div className="spwrap">
          {edge.strip.includes("start") && (
            <span className="edgehint start" aria-hidden="true"></span>
          )}
          {edge.strip.includes("end") && (
            <span className="edgehint end" aria-hidden="true"></span>
          )}
          <div className="spscroll" ref={spRef}>
          {GROUP_ORDER.map((g) => {
            const gc = groupRows(g.sections);
            const gItems = g.sections.flatMap((s) => pageItems(s));
            const gOn = gItems.filter(m.effective).length;
            const gState =
              gOn === 0 ? "" : gOn === gItems.length ? " on" : " on mix";
            const isOpen = Boolean(open[g.id]);
            return (
              <div key={g.id} style={{ display: "contents" }}>
                <div
                  className="grow"
                  {...act(() => setOpen((o) => ({ ...o, [g.id]: !o[g.id] })))}
                  aria-expanded={isOpen}
                >
                  <span className="arw">{isOpen ? "⌄" : "›"}</span>
                  <span className="gnm">{g.label}</span>
                  <span className="gct">
                    <b>{gc.on}</b> من {gc.total}
                  </span>
                  <span
                    className={p.unknown ? "sw unk" : `sw${gState}`}
                    role="switch"
                    aria-checked={
                      gState.includes("mix") ? "mixed" : gState !== ""
                    }
                    aria-label={g.label}
                    tabIndex={locked ? -1 : 0}
                    onClick={(e) => {
                      e.stopPropagation();
                      if (!locked)
                        m.setMany(gItems, () => gOn !== gItems.length);
                    }}
                  >
                    <i />
                  </span>
                </div>
                {isOpen &&
                  g.sections.map((s) => {
                    const c = rowsOf(s);
                    const st = m.sectionState(s);
                    const pct = c.total
                      ? Math.round((c.on / c.total) * 100)
                      : 0;
                    return (
                      <div
                        key={s}
                        className={`crow${selected === s ? " act" : ""}`}
                        {...act(() => {
                          setSelected(s);
                          setFilter("all");
                          setSearch("");
                        })}
                        aria-current={selected === s}
                      >
                        <div className="cr1">
                          <span className="cn">
                            {SECTION_LABEL[s]}
                            {selected === s && <b className="cd" />}
                          </span>
                          <span className="cc">
                            <b>{c.on}</b> من {c.total}
                          </span>
                        </div>
                        <div className="bar">
                          <div
                            className={`fill${c.on === 0 ? " empty" : c.on < c.total ? " part" : ""}`}
                            style={{ width: `${pct}%` }}
                          />
                        </div>
                        <span
                          className={
                            p.unknown
                              ? "sw unk"
                              : `sw${st === "off" ? "" : st === "on" ? " on" : " on mix"}`
                          }
                          role="switch"
                          aria-checked={st === "mix" ? "mixed" : st === "on"}
                          aria-label={SECTION_LABEL[s]}
                          tabIndex={locked ? -1 : 0}
                          onClick={(e) => {
                            e.stopPropagation();
                            if (!locked) pageSwitch(s, st !== "on");
                          }}
                        >
                          <i />
                        </span>
                      </div>
                    );
                  })}
              </div>
            );
          })}
          {/* the two panels are not permission pages: their own block, outside every group, so no
              group counter can be read as if it covered them */}
          <div className="pnlh">لوحات مش ضمن عدّاد الصلاحيات</div>
          <div
            className={`crow pnlrow${isApproval ? " act" : ""}`}
            {...act(() => {
              setSelected("approval");
              setFilter("all");
              setSearch("");
            })}
            aria-current={isApproval}
          >
            <div className="cr1">
              <span className="cn">اعتماد المستندات</span>
              <span className="cc">
                <b>{apprGranted}</b> من {DOC_TYPES.length}
              </span>
            </div>
            <span
              className={
                p.unknown ? "sw unk" : `sw${apprGranted === 0 ? "" : " on mix"}`
              }
            >
              <i />
            </span>
          </div>
          <div
            className={`crow pnlrow${isLimits ? " act" : ""}`}
            {...act(() => {
              setSelected("limits");
              setFilter("all");
              setSearch("");
            })}
            aria-current={isLimits}
          >
            <div className="cr1">
              <span className="cn">
                السقوف المالية
                {isLimits && <b className="cd" />}
              </span>
              <span className="cc">
                {limitsOff ? (
                  <i className="limchip">مش متفعّلة</i>
                ) : (
                  <>
                    <b>{limitsOn}</b> من 3
                  </>
                )}
              </span>
            </div>
            <span className={`sw${limitsOff || limitsOn === 0 ? "" : " on mix"}`}>
              <i />
            </span>
          </div>
          </div>
          </div>
        </div>

        <div className={isLimits ? "card dp limwrap" : "card dp"}>
          {isLimits ? (
            <LimitsPanel
              userName={p.userName}
              isAdminUser={p.isAdminUser}
              status={p.limitsStatus ?? "loading"}
              values={p.limits ?? null}
              saving={Boolean(p.limitsSaving)}
              error={p.limitsError ?? null}
              onSave={(v) => p.onSaveLimits?.(v)}
            />
          ) : isApproval ? (
            <div className="dh">
              <h2>
                اعتماد المستندات
                <span className="who">
                  <b className="wa">{initials}</b>
                  {p.userName}
                </span>
                <span
                  className="sa"
                  style={{ marginInlineStart: "auto" }}
                  {...act(() => !apprOff && m.setAllDocs(true))}
                >
                  تفعيل الكل
                </span>
                <span
                  className="sa"
                  {...act(() => !apprOff && m.setAllDocs(false))}
                >
                  تعطيل الكل
                </span>
              </h2>
            </div>
          ) : (
            <div className="dh">
              <h2>
                {SECTION_LABEL[sec as SectionKey]}
                <svg className="q" viewBox="0 0 24 24">
                  <circle cx="12" cy="12" r="9.5" />
                  <path d="M9.5 9.5a2.6 2.6 0 1 1 3.6 2.4c-.8.4-1.1 1-1.1 1.8M12 17.2v.1" />
                </svg>
                <span>
                  {onCount} من {rowTotal} صلاحية
                </span>
                <span
                  className="sa"
                  style={{ marginInlineStart: "auto" }}
                  {...act(() => !locked && m.setMany(items, () => true))}
                >
                  تفعيل الكل
                </span>
                <span
                  className="sa"
                  {...act(() => !locked && m.setMany(items, () => false))}
                >
                  تعطيل الكل
                </span>
              </h2>
            </div>
          )}
          <div className="body">
            {isApproval && (
              <div className="info1">
                على الشخص مش على الدور: ما بيتغيرش لو غيّرت الدور، وبيتحفظ بزرار
                &quot;حفظ الاعتماد&quot;.
                {apprOff && " (يتفعّل بعد تطبيق الميجريشن)"}
              </div>
            )}
            <div className="tbw">
              <div className="sbwrap">
              {edge.filters.includes("start") && (
                <span className="edgehint start" aria-hidden="true"></span>
              )}
              {edge.filters.includes("end") && (
                <span className="edgehint end" aria-hidden="true"></span>
              )}
              <div className="sb" ref={sbRef}>
                <div className="srx">
                  <Mag />
                  <input
                    className="srin"
                    value={search}
                    onChange={(e) => setSearch(e.target.value)}
                    placeholder={
                      isPhone ? "ابحث..." : "ابحث في اسم الصلاحية أو وصفها..."
                    }
                    aria-label="بحث في الصلاحيات"
                  />
                </div>
                <div className="seg">
                  {segs.map(([k, label, n]) => (
                    <span
                      key={k}
                      className={`sgm${filter === k ? " on" : ""}`}
                      {...act(() => setFilter(k))}
                      aria-pressed={filter === k}
                    >
                      {label} <b>{n}</b>
                    </span>
                  ))}
                </div>
                <span className="cnt">
                  {visibleCount} من {totalCount} صلاحية
                </span>
              </div>
              </div>
            </div>

            {isApproval ? (
              <>
                <div className="gt">
                  أنواع المستندات
                  <em>
                    {apprGranted} من {DOC_TYPES.length}
                  </em>
                </div>
                <div
                  className="tg am"
                  role="note"
                  style={{
                    display: "block",
                    margin: "0 0 10px",
                    whiteSpace: "normal",
                    padding: "8px 12px",
                  }}
                  data-testid="approval-unprotected"
                >
                  تنبيه: الاعتماد هنا تخزين + واجهة، والإنفاذ في التطبيق لسه.
                  طلبات وسجلات الاعتماد ({tablesAr(m.docs[0]?.tables ?? [])})
                  مفتوحة لأي مستخدم في الشركة، فمنح الاعتماد غير محمي بقاعدة
                  البيانات حاليًا.
                </div>
                <div className="dl dl3">
                  <div className="th">
                    <span className="c1">المستند</span>
                    <span className="c2">الوصف</span>
                    <span className="c3">الحالة / المنح</span>
                    <span className="c4">التفعيل</span>
                  </div>
                  {docRows.map((d) => {
                    const granted = m.approvals[d.key];
                    const g = p.raw.itemRows.find((r) => r.key === d.key);
                    return (
                      <div className="tr" key={d.key}>
                        <b className="c1">{d.name}</b>
                        <span className="c2">{d.desc}</span>
                        <div className="c3">
                          <span
                            className={`bd ${granted ? "gr" : "of"}`}
                            title="تخزين + واجهة، والإنفاذ في التطبيق لسه"
                          >
                            {granted ? "ممنوح" : "غير ممنوح"}
                          </span>
                          <small>
                            {granted && g?.by
                              ? `بواسطة ${g.by}${g.at ? ` · ${fmtDate(g.at)}` : ""}`
                              : granted
                                ? "سيُمنح عند الحفظ"
                                : "لم يُمنح بعد"}
                          </small>
                        </div>
                        <div className="c4">
                          <Switch
                            unk={p.unknown}
                            on={granted}
                            locked={apprOff}
                            label={d.name}
                            onChange={() => m.toggleDoc(d.key)}
                          />
                        </div>
                      </div>
                    );
                  })}
                  <div className="tf">
                    <span>{DOC_TYPES.length} أنواع مستندات</span>
                    <span>
                      ممنوح <b>{apprGranted}</b> · غير ممنوح{" "}
                      <b>{DOC_TYPES.length - apprGranted}</b>
                    </span>
                  </div>
                </div>
              </>
            ) : (
              <>
                {basic.length > 0 && (
                  <div>
                    <div className="gt">
                      الصلاحيات الأساسية<em>{basic.length}</em>
                    </div>
                    <div className="g4">
                      {basic.map((it) => (
                        <div className="act4" key={it.id}>
                          <div className="a1">
                            <span className="al">
                              {it.label}
                              {m.differs(it) && <b className="cd" />}
                            </span>
                            <Switch
                              unk={p.unknown}
                              on={m.effective(it)}
                              locked={disabledFor(it)}
                              label={it.label}
                              onChange={() => m.toggle(it)}
                            />
                          </div>
                          <div className="ad">
                            {it.desc}
                          </div>
                        </div>
                      ))}
                    </div>
                  </div>
                )}
                {(extras.length > 0 || hasApprovalRow || sens.length > 0) && (
                  <div className="two">
                    {(extras.length > 0 || hasApprovalRow) && (
                      <div className="ex">
                        <div className="exh">
                          <b>إجراءات إضافية</b>
                          <em>{extras.length + (hasApprovalRow ? 1 : 0)}</em>
                        </div>
                        {(() => {
                          const at = Math.min(
                            (sec && m.approveIndex[sec]) ?? extras.length,
                            extras.length,
                          );
                          const rows = extras.map((it) => (
                            <Row key={it.id} it={it} />
                          ));
                          if (hasApprovalRow)
                            rows.splice(
                              at,
                              0,
                              <div className="ur" key="approval-row">
                                <div className="ut">
                                  <b>الاعتماد</b>
                                  <span>بيتحدد من قسم اعتماد المستندات</span>
                                </div>
                                <em
                                  className="tg pu"
                                  title="الاعتماد تخزين + واجهة، والإنفاذ في التطبيق لسه"
                                >
                                  🔒 من خارج الدور
                                </em>
                                <Switch
                                  unk={p.unknown}
                                  on={Boolean(docOf && m.approvals[docOf])}
                                  locked
                                  label="الاعتماد"
                                />
                              </div>,
                            );
                          return rows;
                        })()}
                      </div>
                    )}
                    {sens.length > 0 && (
                      <div className="sx">
                        <div className="sxh">
                          <b>
                            <i className="wi">!</i>صلاحيات حساسة
                            <em>{sens.length}</em>
                          </b>
                          <span>
                            {sec === "invoices"
                              ? "إلغاء الفاتورة وتعديلها بعد الاعتماد بيغيّروا الأرقام المحاسبية. الأسعار والأرباح لو اتقفلت، تظهر الفاتورة بدونها."
                              : "الصلاحيات دي بتغيّر أرقام أو بتكشف بيانات مالية. راجعها قبل الحفظ."}
                          </span>
                        </div>
                        {sens.map((it) => (
                          <Row key={it.id} it={it} />
                        ))}
                      </div>
                    )}
                  </div>
                )}
                {shown.length === 0 && !hasApprovalRow && (
                  <div
                    className="ad"
                    style={{ padding: 24, textAlign: "center" }}
                  >
                    لا توجد صلاحيات مطابقة
                  </div>
                )}
              </>
            )}
          </div>
        </div>
      </div>

      <div className="save">
        <div className="sv">
          {/* one formula at 1440 and 390: the same two counters in the same words */}
          <span className="svt">
            <b className="chg">{m.diff.permissionChanges}</b> تعديل لم يُحفظ ·{" "}
            <b className="chg2">{m.diff.approvalChanges}</b> اعتماد لم يُحفظ
          </span>
          <span className="svm">
            <b className="chg">{m.diff.permissionChanges}</b> تعديل لم يُحفظ
            <br />
            <b className="chg2">{m.diff.approvalChanges}</b> اعتماد لم يُحفظ
          </span>
        </div>
        <div className="btns">
          <button
            className="btn p"
            type="button"
            disabled={locked || p.saving || m.diff.permissionChanges === 0}
            onClick={() =>
              p.onSavePermissions({
                matrix: m.diff.matrix,
                features: m.diff.features,
              })
            }
          >
            حفظ الصلاحيات
          </button>
          <button
            className="btn p2"
            type="button"
            disabled={apprOff || p.saving || m.diff.approvalChanges === 0}
            onClick={() => p.onSaveApprovals(m.diff.approvalsChanged)}
          >
            حفظ الاعتماد
          </button>
          <button className="btn s" type="button" onClick={m.reset}>
            تراجع
          </button>
        </div>
      </div>
    </div>
  );
}
