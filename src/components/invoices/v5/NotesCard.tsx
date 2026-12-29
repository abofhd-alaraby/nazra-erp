/**
 * v5 invoice screen — card 3 «الملاحظات».
 *
 * Item 4 (نص جاهز): the ready-made notes list opens next to the customer-visible
 * notes box and appends the chosen text. Internal notes never print.
 */
import { useState } from "react";
import { StickyNote, ChevronDown, Lock } from "lucide-react";

export interface NotesCardProps {
  notes: string;
  onNotesChange: (value: string) => void;
  internalNotes: string;
  onInternalNotesChange: (value: string) => void;
  templates: string[];
  onUseTemplate: (template: string) => void;
  /** false when invoices.internal_notes does not exist: the field is shown locked */
  internalNotesAvailable?: boolean;
}

export function NotesCard(props: NotesCardProps) {
  const {
    notes,
    onNotesChange,
    internalNotes,
    onInternalNotesChange,
    templates,
    onUseTemplate,
    internalNotesAvailable = false,
  } = props;
  const [templatesOpen, setTemplatesOpen] = useState(false);

  return (
    <section className="card notes-card">
      <div className="card-h">
        <span className="n">3</span>
        <h2>الملاحظات</h2>
        <span className="end">اختياري — تُحفظ مع الفاتورة</span>
      </div>
      <div className="card-b">
        <div className="row2" style={{ marginTop: 0 }}>
          <div>
            <label className="lbl" htmlFor="nzv5-notes">
              ملاحظات تظهر للعميل
              <span className="tpl-wrap">
                <button
                  type="button"
                  className="tpl-btn"
                  onClick={() => setTemplatesOpen((open) => !open)}
                  aria-expanded={templatesOpen}
                >
                  <StickyNote />
                  نص جاهز
                  <ChevronDown style={{ width: 10, height: 10 }} />
                </button>
                {templatesOpen && (
                  <div className="pop tpl-pop" style={{ display: "block" }}>
                    {templates.map((template) => (
                      <button
                        key={template}
                        type="button"
                        className="tpl-item"
                        onClick={() => {
                          onUseTemplate(template);
                          setTemplatesOpen(false);
                        }}
                      >
                        {template}
                      </button>
                    ))}
                  </div>
                )}
              </span>
            </label>
            <div
              className="field"
              style={{ height: 46, alignItems: "flex-start", paddingTop: 7 }}
            >
              <textarea
                id="nzv5-notes"
                className="nzv5-textarea"
                placeholder="مثال: التسليم يوم السبت قبل الظهر — اكتب اللي يظهر للعميل."
                value={notes}
                onChange={(event) => onNotesChange(event.target.value)}
              />
            </div>
          </div>
          <div>
            <label className="lbl" htmlFor="nzv5-internal-notes">
              <Lock
                style={{ width: 11, height: 11, color: "var(--muted-2)" }}
              />
              ملاحظات داخلية (لا تظهر للعميل)
              <span className="inline-hint">
                {internalNotesAvailable ? "اختياري" : "غير متاح"}
              </span>
            </label>
            <div
              className={`field${internalNotesAvailable ? "" : " nzv5-field-locked"}`}
              style={{ height: 46, alignItems: "flex-start", paddingTop: 7 }}
            >
              <textarea
                id="nzv5-internal-notes"
                className="nzv5-textarea"
                placeholder={
                  internalNotesAvailable
                    ? "ملاحظة داخلية — مش بتظهر للعميل."
                    : ""
                }
                value={internalNotesAvailable ? internalNotes : ""}
                onChange={(event) => onInternalNotesChange(event.target.value)}
                disabled={!internalNotesAvailable}
                title={
                  internalNotesAvailable
                    ? undefined
                    : "العمود internal_notes لسه مش موجود — الملاحظة هتضيع لو اتكتبت"
                }
              />
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
