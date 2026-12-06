import { useEffect, useState } from "react";

/** one ceiling: the user's own value (null = inherit) and the value the role carries */
export interface LimitCell {
  override: number | null;
  role: number | null;
}
export interface LimitsView {
  invoice: LimitCell;
  credit: LimitCell;
  discount: LimitCell;
}

type Key = "invoice" | "credit" | "discount";

const ROWS: Array<{ key: Key; label: string; unit: string }> = [
  { key: "invoice", label: "الحد الأقصى لقيمة الفاتورة", unit: "ج.م" },
  { key: "credit", label: "الحد الأقصى لحد الائتمان", unit: "ج.م" },
  { key: "discount", label: "الحد الأقصى لنسبة الخصم", unit: "%" },
];

const fmt = (n: number | null) =>
  n === null ? null : n.toLocaleString("ar-EG-u-nu-latn");

export interface LimitsPanelProps {
  userName: string;
  isAdminUser: boolean;
  status: "ready" | "loading" | "error";
  values: LimitsView | null;
  saving: boolean;
  onSave: (v: Record<Key, number | null>) => void;
}

/**
 * Per-user financial ceilings. A ceiling here beats the role's ceiling, higher or lower.
 * Empty = inherit the role, 0 = block. Nothing is ever written as 999999999.
 */
export default function LimitsPanel(p: LimitsPanelProps) {
  const [draft, setDraft] = useState<Record<Key, number | null>>({
    invoice: null,
    credit: null,
    discount: null,
  });

  useEffect(() => {
    if (!p.values) return;
    setDraft({
      invoice: p.values.invoice.override,
      credit: p.values.credit.override,
      discount: p.values.discount.override,
    });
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
  const stateOf = (k: Key) => {
    if (draft[k] === null) return { cls: "inh", text: "موروث" };
    if (draft[k] === 0) return { cls: "zero", text: "ممنوع" };
    return { cls: "ov", text: "مخصص" };
  };
  const toggle = (k: Key) =>
    setDraft((d) => ({
      ...d,
      [k]: d[k] === null ? (values[k].role ?? 0) : null,
    }));

  return (
    <div className="lim">
      <div className="limh">
        <b>السقوف المالية</b>
        <span className="tag">تخصيص لهذا المستخدم</span>
        <span className="hint">فاضي = وراثة من الدور · 0 = منع تام</span>
      </div>
      {p.isAdminUser && (
        <div className="limwarn">
          هذا المستخدم أدمن — أي سقف هنا هيمنعه من العمليات المالية اللي تعدّيه.
        </div>
      )}
      {ROWS.map((r) => {
        const st = stateOf(r.key);
        const inherited = draft[r.key] === null;
        const roleValue = values[r.key].role;
        return (
          <div className="limr" key={r.key}>
            <div className="liml">
              <b>{r.label}</b>
              <span>
                {roleValue === null || roleValue === 0
                  ? "الدور بلا سقف"
                  : `قيمة الدور: ${fmt(roleValue)} ${r.unit}`}
              </span>
            </div>
            <div className="swi">
              <span
                className={`sw${inherited ? "" : " on"}`}
                role="switch"
                aria-checked={!inherited}
                aria-label={`تخصيص ${r.label}`}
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
              تخصيص
            </div>
            <div className="val">
              <input
                type="number"
                min={0}
                max={r.key === "discount" ? 100 : undefined}
                disabled={inherited}
                value={draft[r.key] === null ? "" : String(draft[r.key])}
                placeholder={roleValue === null ? "بلا سقف" : String(roleValue)}
                aria-label={r.label}
                onChange={(e) => {
                  const raw = e.target.value;
                  setDraft((d) => ({
                    ...d,
                    [r.key]: raw === "" ? null : Number(raw),
                  }));
                }}
              />
              <span className="unit">{r.unit}</span>
            </div>
            <span className={`stt ${st.cls}`}>{st.text}</span>
          </div>
        );
      })}
      <div className="foot">
        <button
          type="button"
          className="btn p"
          disabled={p.saving}
          onClick={() => p.onSave(draft)}
        >
          {p.saving ? "جارٍ الحفظ..." : "حفظ السقوف"}
        </button>
        <span className="limnote">
          حفظ السقوف منفصل عن حفظ الصلاحيات، ومش بيغيّر صلاحيات {p.userName}.
        </span>
      </div>
    </div>
  );
}
