/**
 * v5 invoice screen — the sticky bottom bar.
 *
 * Item 1 lives here: over the credit limit, a credit or installment invoice
 * cannot be issued until the reason (or the approval number) is typed, while a
 * cash invoice only shows a warning. Item 8 also lives here: the WhatsApp button
 * sits in the bar, on the screen itself, not on the saved invoice's page.
 */
import {
  AlertTriangle,
  Box,
  Check,
  MessageCircle,
  Printer,
} from "lucide-react";
import { money } from "@/lib/invoices/v5/format";
import type { CreditLimitResult } from "@/lib/invoices/creditLimit";

export interface StickyBarProps {
  total: number;
  customerName: string | null;
  dueDateLabel: string;
  stockNoteText: string;
  ready: boolean;
  credit: CreditLimitResult;
  reason: string;
  onReasonChange: (value: string) => void;
  /** false until invoices.credit_override_reason exists; the field then refuses input */
  reasonPersistenceAvailable?: boolean;
  onWhatsApp: () => void;
  onPreview: () => void;
  onIssue: () => void;
  issuing?: boolean;
}

export function StickyBar(props: StickyBarProps) {
  const {
    total,
    customerName,
    dueDateLabel,
    stockNoteText,
    ready,
    credit,
    reason,
    onReasonChange,
    reasonPersistenceAvailable = true,
    onWhatsApp,
    onPreview,
    onIssue,
    issuing = false,
  } = props;

  const blocked =
    (credit.blocked && !reason.trim()) ||
    (credit.blocked && !reasonPersistenceAvailable);

  return (
    <div className="stickybar">
      <div className="sb-total">
        <div className="l">الإجمالي المستحق</div>
        <div className="v">
          {money(total)} <small>ج.م</small>
        </div>
      </div>

      <div className="sb-cust">
        <b>{customerName ?? "بدون عميل"}</b>
        <span>
          الاستحقاق <span className="mono">{dueDateLabel || "—"}</span>
        </span>
      </div>

      <div className="sb-note">
        <Box style={{ width: 10, height: 10 }} />
        {stockNoteText}
      </div>

      {ready && (
        <div className="chip green sb-state" style={{ height: 22 }}>
          <Check />
          جاهزة للإصدار
        </div>
      )}

      {credit.state === "warn" && (
        <div className="sb-warn warn-only">
          <AlertTriangle />
          <span>
            تجاوز حد الائتمان — تنبيه فقط
            <br />
            الدفع نقدي فمفيش منع
          </span>
        </div>
      )}

      {credit.state === "block" && (
        <div className="sb-reason block-only">
          <span className="rl">
            <AlertTriangle />
            تجاوز حد الائتمان — الآجل والتقسيط ممنوعين
          </span>
          <span className="rf">
            <span className="req">*</span>
            <input
              className="nzv5-reason-input"
              placeholder={
                reasonPersistenceAvailable
                  ? "سبب التجاوز أو رقم الموافقة..."
                  : "غير متاح — العمود لسه مش موجود"
              }
              value={reason}
              onChange={(event) => onReasonChange(event.target.value)}
              aria-label="سبب تجاوز حد الائتمان"
              disabled={!reasonPersistenceAvailable}
              title={
                reasonPersistenceAvailable
                  ? undefined
                  : "العمود credit_override_reason لسه مش موجود — السبب هيضيع لو اتكتب"
              }
            />
          </span>
        </div>
      )}

      <div className="sb-actions">
        <button
          type="button"
          className="btn btn-ghost btn-lg btn-wa"
          onClick={onWhatsApp}
        >
          <MessageCircle />
          إرسال واتساب
        </button>
        <button
          type="button"
          className="btn btn-ghost btn-lg"
          onClick={onPreview}
        >
          <Printer style={{ width: 13, height: 13 }} />
          معاينة A4
        </button>
        <button
          type="button"
          className="btn btn-primary btn-lg btn-issue"
          onClick={onIssue}
          disabled={issuing || blocked}
          title={blocked ? "اكتب سبب التجاوز أو رقم الموافقة الأول" : undefined}
        >
          <Check style={{ width: 14, height: 14 }} />
          {issuing ? "جارٍ الإصدار..." : "إصدار الفاتورة"}
        </button>
      </div>
    </div>
  );
}
