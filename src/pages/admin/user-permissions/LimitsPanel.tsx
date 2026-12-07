import { Fragment, useEffect, useState } from "react";
import {
  changedLimits,
  clearedLimits,
  fullLimits,
  resolveLimit,
  stateOfOverride,
  type LimitKey,
  type LimitKind,
} from "./limitInput";

/** one ceiling: the user's own value (null = inherit) and the value the role carries */
export interface LimitCell {
  override: number | null;
  role: number | null;
}
export interface LimitsView {
  invoice: LimitCell;
  credit: LimitCell;
  discount: LimitCell;
  /** the whole user is stopped: every financial operation above zero is refused */
  suspended: boolean;
  /** false when the deployed get_user_limits is an older revision that cannot store a stop */
  supportsSuspend: boolean;
}

/** what the panel sends: the ceilings that changed, and the stop switch when it moved */
export type LimitsPayload = Partial<Record<LimitKey, number | null>> & {
  suspended?: boolean;
};

type Key = LimitKey;

const ROWS: Array<{ key: Key; label: string; kind: LimitKind }> = [
  { key: "invoice", label: "الحد الأقصى لقيمة الفاتورة", kind: "money" },
  { key: "credit", label: "الحد الأقصى لحد الائتمان", kind: "money" },
  { key: "discount", label: "الحد الأقصى لنسبة الخصم", kind: "percent" },
];

// the panel uses the same Latin digits and grouping as the rest of the app (18, 89, 50,000.00 ج.م);
// it is not an exception any more
const num = (n: number) =>
  new Intl.NumberFormat("en-US", { maximumFractionDigits: 2 }).format(n);

/** 50000 → 50,000.00 ج.م */
const money = (n: number) =>
  `${new Intl.NumberFormat("en-US", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format(n)} ج.م`;

/** 10 → 10% */
const percent = (n: number) => `${num(n)}%`;

const asText = (n: number, kind: LimitKind) => (kind === "percent" ? percent(n) : money(n));

/** one row of the panel: the switch, and the raw text in the box */
type Row = { mode: "inherit" | "custom"; text: string };

const emptyRows = (): Record<Key, Row> => ({
  invoice: { mode: "inherit", text: "" },
  credit: { mode: "inherit", text: "" },
  discount: { mode: "inherit", text: "" },
});

/** the stored ceilings, back into the panel: no override = inherit, 0 = block, a number = limit */
const rowsFrom = (v: LimitsView): Record<Key, Row> => {
  const one = (override: number | null): Row =>
    override === null
      ? { mode: "inherit", text: "" }
      : { mode: "custom", text: num(override) };
  return {
    invoice: one(v.invoice.override),
    credit: one(v.credit.override),
    discount: one(v.discount.override),
  };
};

const savedOf = (v: LimitsView): Record<Key, number | null> => ({
  invoice: v.invoice.override,
  credit: v.credit.override,
  discount: v.discount.override,
});

export interface LimitsPanelProps {
  userName: string;
  isAdminUser: boolean;
  /** "unavailable" = the ceilings migration is not applied on this database yet */
  status: "ready" | "loading" | "error" | "unavailable";
  values: LimitsView | null;
  saving: boolean;
  /** what the database said when it refused the last save */
  error?: string | null;
  /** only the keys that changed; a missing key leaves that ceiling untouched */
  onSave: (v: LimitsPayload) => void;
}

/**
 * Per-user financial ceilings. A ceiling here can only lower the role's ceiling, never raise it:
 * the database applies least(override, role), and a value typed above the role's is shown as
 * stored but flagged with what will actually be enforced.
 * Empty = inherit the role, 0 = block. Nothing is ever written as 999999999.
 */
export default function LimitsPanel(p: LimitsPanelProps) {
  const [draft, setDraft] = useState<Record<Key, Row>>(emptyRows);
  // the stop switch: one control instead of three zeros, and it never touches a ceiling
  const [stopDraft, setStopDraft] = useState(false);
  // a save that would remove an existing ceiling, or stop the user, waits here until confirmed
  const [pending, setPending] = useState<{
    payload: LimitsPayload;
    cleared: Key[];
    stop: boolean | null;
  } | null>(null);

  useEffect(() => {
    if (!p.values) return;
    setDraft(rowsFrom(p.values));
    setStopDraft(Boolean(p.values.suspended));
    setPending(null);
  }, [p.values]);

  if (p.status === "loading") {
    return (
      <div className="lim" role="status">
        <div className="limh">
          <b>السقوف المالية</b>
        </div>
        <div className="limempty">جارٍ تحميل السقوف...</div>
      </div>
    );
  }
  if (p.status === "unavailable") {
    return (
      <div className="lim" role="status">
        <div className="limh">
          <b>السقوف المالية</b>
          <span className="tag">مش متفعّلة</span>
        </div>
        <div className="limempty">
          السقوف المالية لسه مش متفعّلة على قاعدة البيانات — ميجريشن السقوف محتاج يتطبّق الأول.
          مفيش حاجة اتغيّرت، والصلاحيات فوق شغالة عادي وحفظها مستقل عن السقوف.
        </div>
      </div>
    );
  }
  if (p.status === "error" || !p.values) {
    return (
      <div className="lim" role="alert">
        <div className="limh">
          <b>السقوف المالية</b>
        </div>
        <div className="limempty">غير معرّف: تعذّر تحميل سقوف المستخدم.</div>
      </div>
    );
  }

  const values = p.values;
  const saved = savedOf(values);

  /** what this row means, and why it cannot be saved when it cannot */
  const resolvedOf = (k: Key) =>
    draft[k].mode === "inherit"
      ? { ok: true as const, value: null }
      : resolveLimit("limit", draft[k].text, ROWS.find((r) => r.key === k)!.kind);

  /** the role's value when the typed ceiling is above it, so the panel can say what will apply */
  const cappedTo = (k: Key): number | null => {
    const res = resolvedOf(k);
    const role = values[k].role;
    if (!res.ok || res.value === null || res.value <= 0) return null;
    if (role === null || role <= 0) return null;
    return res.value > role ? role : null;
  };

  const errorOf = (k: Key): string | null => {
    const r = resolvedOf(k);
    return r.ok ? null : r.error;
  };

  const nextValues = (): Record<Key, number | null> => {
    const out = {} as Record<Key, number | null>;
    ROWS.forEach((r) => {
      const res = resolvedOf(r.key);
      out[r.key] = res.ok ? res.value : null;
    });
    return out;
  };

  const hasError = ROWS.some((r) => errorOf(r.key) !== null);
  const changed = changedLimits(nextValues(), saved);
  const nothingChanged = Object.keys(changed).length === 0;
  const stopChanged = stopDraft !== Boolean(values.suspended);
  const canSave =
    !p.saving && !hasError && (!nothingChanged || stopChanged) && pending === null;

  const submit = () => {
    if (!canSave) return;
    // the full state, never a diff: the deployed body may read a missing key as null
    const payload: LimitsPayload = { ...fullLimits(nextValues()) };
    if (stopChanged) payload.suspended = stopDraft;
    const cleared = clearedLimits(nextValues(), saved);
    // both are writes the user should see before they happen
    if (cleared.length > 0 || stopChanged) {
      setPending({ payload, cleared, stop: stopChanged ? stopDraft : null });
      return;
    }
    p.onSave(payload);
  };

  const toggle = (k: Key) => {
    setPending(null);
    setDraft((d) => {
      if (d[k].mode === "custom") return { ...d, [k]: { mode: "inherit", text: "" } };
      // a custom ceiling starts from the role's value when it has one; there is no "no limit"
      // choice here, so the starting number is never 0
      const role = values[k].role;
      return { ...d, [k]: { mode: "custom", text: role && role > 0 ? num(role) : "" } };
    });
  };

  return (
    <div className="lim">
      <div className="limh">
        <b>السقوف المالية</b>
        <span className="tag">تخصيص لهذا المستخدم</span>
        <span className="hint">
          «حد مخصص» مقفول = زي الدور · رقم = سقف مخصص · 0 = ممنوع
        </span>
      </div>
      <div className={stopDraft && values.supportsSuspend ? "limstop on" : "limstop"}>
        <div className="limstopl">
          <b>إيقاف المستخدم</b>
          <span>
            {!values.supportsSuspend
              ? "الإيقاف لسه مش متفعّل — النسخة المنشورة من الدالة مش بتخزّنه. محتاج ميجريشن السقوف يتطبّق الأول."
              : stopDraft
                ? "موقوف: كل العمليات المالية فوق الصفر مرفوضة، وسقوفه محفوظة زي ما هي وترجع بمجرد إلغاء الإيقاف."
                : "مفتوح: بيشتغل بسقوفه العادية. الإيقاف بيمنعه كله مرة واحدة من غير ما يلمس السقوف."}
          </span>
        </div>
        {values.supportsSuspend ? (
          <span
            className={`sw${stopDraft ? " on" : ""}`}
            role="switch"
            aria-checked={stopDraft}
            aria-label="إيقاف المستخدم"
            tabIndex={0}
            onClick={() => {
              setPending(null);
              setStopDraft((v) => !v);
            }}
            onKeyDown={(e) => {
              if (e.key === "Enter" || e.key === " ") {
                e.preventDefault();
                setPending(null);
                setStopDraft((v) => !v);
              }
            }}
          >
            <i />
          </span>
        ) : (
          <span className="tag">مش متاح دلوقتي</span>
        )}
      </div>
      {p.isAdminUser && (
        <div className="limwarn">
          هذا المستخدم أدمن — أي سقف هنا هيمنعه من العمليات المالية اللي تعدّيه.
        </div>
      )}
      {ROWS.map((r) => {
        const res = resolvedOf(r.key);
        const err = res.ok ? null : res.error;
        const st = stateOfOverride(res.ok ? res.value : null);
        const stText = !res.ok ? "غير صالح" : st === "inherit" ? "زي الدور" : st === "block" ? "ممنوع" : "مخصص";
        const stCls = !res.ok ? "zero" : st === "inherit" ? "inh" : st === "block" ? "zero" : "ov";
        const inherited = draft[r.key].mode === "inherit";
        const roleValue = values[r.key].role;
        const shownText = draft[r.key].text;
        const phText = roleValue === null || roleValue === 0 ? "بلا سقف" : num(roleValue);
        const boxText = shownText || phText;
        return (
          <Fragment key={r.key}>
            <div className="limr">
            <div className="liml">
              <b>{r.label}</b>
              <span>
                {roleValue === null || roleValue === 0 ? (
                  <i className="limchip">سقف الدور: بلا سقف</i>
                ) : (
                  `قيمة الدور: ${asText(roleValue, r.kind)}`
                )}
              </span>
            </div>
            <div className="swi">
              <span
                className={`sw${inherited ? "" : " on"}`}
                role="switch"
                aria-checked={!inherited}
                aria-label={`حد مخصص: ${r.label}`}
                tabIndex={0}
                onClick={() => toggle(r.key)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" || e.key === " ") {
                    e.preventDefault();
                    toggle(r.key);
                  }
                }}
              >
                <i />
              </span>
              حد مخصص
            </div>
            <label className={`val${inherited ? " inh" : ""}`}>
              <input
                type="text"
                inputMode="decimal"
                disabled={inherited}
                value={shownText}
                style={{ width: `${Math.max(1, boxText.length) + 0.8}ch` }}
                placeholder={phText}
                aria-label={r.label}
                aria-invalid={err ? true : undefined}
                onChange={(e) => {
                  const text = e.target.value;
                  setPending(null);
                  setDraft((d) => ({ ...d, [r.key]: { mode: "custom", text } }));
                }}
                onBlur={() => {
                  // the box shows the grouped number again once the caret leaves it, never before
                  const parsed = resolvedOf(r.key);
                  if (parsed.ok && parsed.value !== null) {
                    setDraft((d) => ({ ...d, [r.key]: { mode: "custom", text: num(parsed.value as number) } }));
                  }
                }}
              />
              <span className="unit">{r.kind === "money" ? "ج.م" : "%"}</span>
            </label>
            <span className={`stt ${stCls}`}>{stText}</span>
            </div>
            {err && (
              <div className="lerr" role="alert">
                {err}
              </div>
            )}
            {res.ok && res.value === 0 && (
              <div className="limzero" role="alert">
                0 = ممنوع تمامًا، مش بلا حد. لو عايزه زي الدور اقفل «حد مخصص».
              </div>
            )}
            {cappedTo(r.key) !== null && (
              <div className="limhint">
                الفعلي: {asText(cappedTo(r.key) as number, r.kind)} — الأعلى من سقف الدور مش بيتنفّذ.
              </div>
            )}
          </Fragment>
        );
      })}
      <div className="limlegend">
        سقف الدور 0 = بلا سقف · سقف المستخدم 0 = ممنوع · الفراغ = زي الدور
      </div>
      {pending && (
        <div className="lconfirm" role="alert">
          <b>هتشيل سقف قايم.</b> ده تغيير بيتسجّل في سجل التعديلات:
          {pending.stop !== null && (
            <div className="row">
              <span>
                {pending.stop
                  ? "إيقاف المستخدم: هيتمنع من كل العمليات المالية فوق الصفر، وسقوفه تفضل زي ما هي."
                  : "إلغاء الإيقاف: هيرجع يشتغل بسقوفه الحالية."}
              </span>
            </div>
          )}
          <div className="row">
            {pending.cleared.map((k) => (
              <span key={k}>
                {ROWS.find((r) => r.key === k)!.label}: {asText(saved[k] as number, ROWS.find((r) => r.key === k)!.kind)} ← يرجع لسقف الدور
              </span>
            ))}
          </div>
          <div className="row">
            <button type="button" className="btn p" onClick={() => p.onSave(pending.payload)}>
              أيوة، شيله
            </button>
            <button type="button" className="btn" onClick={() => setPending(null)}>
              رجوع
            </button>
          </div>
        </div>
      )}
      {p.error && (
        <div className="lerr" role="alert">
          {p.error}
        </div>
      )}
      <div className="foot">
        <button type="button" className="btn p" disabled={!canSave} onClick={submit}>
          {p.saving ? "جارٍ الحفظ..." : nothingChanged && !stopChanged ? "مفيش تغيير" : "حفظ السقوف"}
        </button>
        <span className="limnote">
          حفظ السقوف منفصل عن حفظ الصلاحيات، ومش بيغيّر صلاحيات {p.userName}.
        </span>
      </div>
    </div>
  );
}
