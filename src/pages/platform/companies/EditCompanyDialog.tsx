/**
 * حوار تعديل بيانات الشركة — اسم · اسم مختصر · مدة تجربة.
 * الدالة: platform_update_tenant (H03). بحراسات النواة نفسها.
 */
import { useEffect, useState } from "react";

import {
  Button,
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  Input,
} from "@/ui";
import { AlertTriangle } from "@/ui/icons";
import { supabase } from "@/integrations/supabase/client";
import type { CompanyRow } from "./types";

interface EditCompanyDialogProps {
  company: CompanyRow | null;
  onOpenChange: (open: boolean) => void;
  onSaved?: () => void;
}

const MESSAGES: Record<string, string> = {
  INVALID_COMPANY_NAME: "اسم الشركة لازم حرفين على الأقل.",
  INVALID_SLUG: "الاسم المختصر: حروف لاتينية صغيرة وأرقام وشرطات، من 3 لـ 40.",
  INVALID_TRIAL_DAYS: "مدة التجربة لازم تكون من 0 لـ 90 يوم.",
  TENANT_NOT_FOUND: "الشركة مش موجودة.",
  "23505": "الاسم المختصر مستخدم بالفعل لشركة تانية.",
};

function messageFor(error: { message?: string; code?: string } | null): string {
  const raw = `${error?.message ?? ""} ${error?.code ?? ""}`;
  for (const [code, message] of Object.entries(MESSAGES))
    if (raw.includes(code)) return message;
  return "التعديل ماحصلش. حاول تاني.";
}

export function EditCompanyDialog({
  company,
  onOpenChange,
  onSaved,
}: EditCompanyDialogProps) {
  const [name, setName] = useState("");
  const [slug, setSlug] = useState("");
  const [trialDays, setTrialDays] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    if (!company) return;
    setName(company.name);
    setSlug(company.slug);
    setTrialDays(
      company.trialDaysLeft === null ? "" : String(company.trialDaysLeft),
    );
    setError("");
  }, [company]);

  async function save() {
    if (!company) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc(
      "platform_update_tenant" as never,
      {
        _tenant_id: company.id,
        _name: name.trim() || null,
        _slug: slug.trim() || null,
        _trial_days: trialDays === "" ? null : Number(trialDays),
      } as never,
    );
    setBusy(false);
    if (rpcError) {
      setError(messageFor(rpcError));
      return;
    }
    onSaved?.();
    onOpenChange(false);
  }

  return (
    <Dialog
      open={company !== null}
      onOpenChange={(next) => !busy && onOpenChange(next)}
    >
      <DialogContent className="max-w-[480px]">
        <DialogHeader>
          <DialogTitle>تعديل الشركة</DialogTitle>
          <DialogDescription>
            الاسم والاسم المختصر ومدة التجربة. الاشتراك ليه إجراءاته من الجدول.
          </DialogDescription>
        </DialogHeader>

        <div className="flex flex-col gap-3 py-1">
          <label className="flex flex-col gap-1">
            <span className="text-[11px] font-bold text-foreground">
              اسم الشركة <span className="text-destructive">*</span>
            </span>
            <Input
              value={name}
              onChange={(e) => setName(e.target.value)}
              disabled={busy}
              className="h-9 text-xs"
            />
          </label>

          <label className="flex flex-col gap-1">
            <span className="text-[11px] font-bold text-foreground">
              الاسم المختصر
            </span>
            <Input
              value={slug}
              onChange={(e) => setSlug(e.target.value)}
              disabled={busy}
              className="h-9 text-xs"
            />
            <span className="text-[10px] text-muted-foreground">
              حروف لاتينية صغيرة وأرقام وشرطات، من 3 لـ 40.
            </span>
          </label>

          <label className="flex w-40 flex-col gap-1">
            <span className="text-[11px] font-bold text-foreground">
              مدة التجربة
            </span>
            <Input
              value={trialDays}
              onChange={(e) =>
                setTrialDays(e.target.value.replace(/[^0-9]/g, ""))
              }
              disabled={busy}
              inputMode="numeric"
              className="h-9 text-xs"
            />
            <span className="text-[10px] text-muted-foreground">
              من 0 لـ 90. بتتحسب من النهاردة.
            </span>
          </label>

          {error && (
            <div className="flex items-start gap-2 rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-xs text-destructive">
              <AlertTriangle className="mt-0.5 size-4 shrink-0" aria-hidden />
              <span>{error}</span>
            </div>
          )}
        </div>

        <DialogFooter className="gap-2">
          <Button
            variant="outline"
            size="sm"
            disabled={busy}
            onClick={() => onOpenChange(false)}
          >
            إلغاء
          </Button>
          <Button
            size="sm"
            disabled={busy || name.trim().length < 2}
            onClick={save}
          >
            {busy ? "بيحفظ…" : "حفظ"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

export default EditCompanyDialog;
