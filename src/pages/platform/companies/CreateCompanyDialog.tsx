/**
 * حوار «شركة جديدة» — مسار المنصة.
 *
 * الحقوق: `platform_provision_tenant_for_owner` (H02) — غلاف رفيع حول
 * `provision_tenant_core`. المالك باراميتر، والحارس إن اللي بينادي مالك منصة.
 * التجهيز ذرّي في معاملة واحدة، فالحالات هنا تلاتة بس: نموذج · انتظار · نتيجة.
 * مفيش «جاري التجهيز» مخزّنة في أي مكان.
 *
 * الحقول الأربعة، وكل واحد ليه سبب مقاس من الدالة نفسها:
 *   اسم الشركة  → tenants.name   (النواة بترفض أقل من حرفين)
 *   الاسم المختصر → tenants.slug  (الاسم العربي مش بيولّد سلَج، فلو فاضي يتولّد عشوائي)
 *   المالك      → user_tenants + profiles.full_name
 *   مدة التجربة → tenants.trial_ends_at (النواة بترفض برّه 0–90)
 */
import { useEffect, useMemo, useState } from "react";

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
import { AlertTriangle, CheckCircle2, Search, X } from "@/ui/icons";
import { supabase } from "@/integrations/supabase/client";
import { cn } from "@/lib/utils";

interface OwnerCandidate {
  id: string;
  full_name: string;
  phone: string;
  email: string;
}

export interface CreatedCompany {
  company_name?: string;
  owner_user_id?: string;
  trial_ends_at?: string;
  [key: string]: unknown;
}

interface CreateCompanyDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onCreated?: (result: CreatedCompany) => void;
}

type Phase = "form" | "submitting" | "success" | "error";

/** أكواد الأخطاء اللي النواة بترميها — رسالة لكل واحد، مش رسالة عامة. */
const ERROR_MESSAGES: Record<string, string> = {
  INVALID_COMPANY_NAME: "اسم الشركة لازم حرفين على الأقل.",
  EMAIL_NOT_CONFIRMED: "بريد المالك مش مؤكد. التجهيز بيرفض الحساب ده.",
  ALREADY_PROVISIONED:
    "الحساب المختار مالك لشركة بالفعل — مستخدم واحد = شركة واحدة.",
  PLATFORM_ADMIN_IS_NOT_A_TENANT:
    "الحساب المختار مالك منصة، ومينفعش يكون مالك شركة.",
  PENDING_INVITE:
    "على بريد المالك دعوة معلّقة لشركة — لازم يفتحها بدل إنشاء شركة جديدة.",
  INVALID_TRIAL_DAYS: "مدة التجربة لازم تكون من 0 لـ 90 يوم.",
  OWNER_REQUIRED: "اختر مالك الشركة.",
  NOT_AUTHENTICATED: "الجلسة انتهت. سجّل دخول تاني.",
};

function messageFor(error: { code?: string; message?: string } | null): string {
  if (!error) return "الشركة ماتعملتش.";
  const raw = `${error.message ?? ""} ${error.code ?? ""}`;
  for (const [code, message] of Object.entries(ERROR_MESSAGES)) {
    if (raw.includes(code)) return message;
  }
  if (raw.includes("23505"))
    return "الاسم المختصر مستخدم بالفعل لشركة تانية. غيّره وحاول تاني.";
  return "الشركة ماتعملتش. القاعدة رجعت زي ما كانت — حاول تاني.";
}

export function CreateCompanyDialog({
  open,
  onOpenChange,
  onCreated,
}: CreateCompanyDialogProps) {
  const [phase, setPhase] = useState<Phase>("form");
  const [name, setName] = useState("");
  const [slug, setSlug] = useState("");
  const [trialDays, setTrialDays] = useState("14");
  const [owner, setOwner] = useState<OwnerCandidate | null>(null);
  const [ownerQuery, setOwnerQuery] = useState("");
  const [candidates, setCandidates] = useState<OwnerCandidate[]>([]);
  const [searching, setSearching] = useState(false);
  const [errorMessage, setErrorMessage] = useState("");
  const [result, setResult] = useState<CreatedCompany | null>(null);

  // بحث المالك في حسابات موجودة بس — مش نص حر.
  useEffect(() => {
    if (!open || owner) return;
    let cancelled = false;
    setSearching(true);
    const timer = window.setTimeout(async () => {
      const { data, error } = await supabase.rpc(
        "platform_owner_candidates" as never,
        {
          _q: ownerQuery,
          _limit: 8,
        } as never,
      );
      if (cancelled) return;
      setSearching(false);
      if (error) {
        setCandidates([]);
        return;
      }
      setCandidates((data ?? []) as OwnerCandidate[]);
    }, 250);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [open, ownerQuery, owner]);

  const canSubmit = useMemo(
    () => name.trim().length >= 2 && owner !== null && phase === "form",
    [name, owner, phase],
  );

  function reset() {
    setPhase("form");
    setName("");
    setSlug("");
    setTrialDays("14");
    setOwner(null);
    setOwnerQuery("");
    setCandidates([]);
    setErrorMessage("");
    setResult(null);
  }

  async function submit() {
    if (!owner) return;
    setPhase("submitting");
    const { data, error } = await supabase.rpc(
      "platform_provision_tenant_for_owner" as never,
      {
        _owner_user_id: owner.id,
        _company_name: name.trim(),
        _owner_full_name: owner.full_name || null,
        _slug: slug.trim() || null,
        _trial_days: Number(trialDays) || 0,
      } as never,
    );

    if (error) {
      setErrorMessage(messageFor(error));
      setPhase("error");
      return;
    }
    setResult((data ?? {}) as CreatedCompany);
    setPhase("success");
    onCreated?.((data ?? {}) as CreatedCompany);
  }

  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        if (phase === "submitting") return; // المعاملة شغالة — القفل مقصود
        if (!next) reset();
        onOpenChange(next);
      }}
    >
      <DialogContent className="max-w-[560px]">
        <DialogHeader>
          <DialogTitle>
            {phase === "success"
              ? "الشركة اتجهزت"
              : phase === "error"
                ? "الشركة ماتعملتش"
                : "شركة جديدة"}
          </DialogTitle>
          <DialogDescription>
            {phase === "success"
              ? "الشركة والمالك والفترة المحاسبية ودليل الحسابات والأدوار اتسجلوا مع بعض."
              : phase === "error"
                ? "مفيش أي حاجة اتسجلت: لا شركة، ولا مالك، ولا فترة محاسبية، ولا دليل حسابات."
                : "التجهيز في معاملة واحدة: الشركة + المالك + الفترة المحاسبية + دليل الحسابات + 6 أدوار."}
          </DialogDescription>
        </DialogHeader>

        {phase === "success" && (
          <div className="flex flex-col gap-2 py-2">
            <div className="flex items-center gap-2 text-sm font-bold text-foreground">
              <CheckCircle2 className="size-5 text-success" aria-hidden />
              {name}
            </div>
            <ul className="flex flex-col gap-1.5 text-xs text-muted-foreground">
              <li>المالك: {owner?.full_name || owner?.email}</li>
              <li>الفترة المحاسبية مفتوحة · دليل الحسابات مزروع · 6 أدوار</li>
              <li>تجربة {trialDays} يوم بدأت</li>
            </ul>
            <p className="text-[11px] text-muted-foreground">
              الخطوة الجاية: ادعُ فريقك من صفحة الشركة.
            </p>
          </div>
        )}

        {phase === "error" && (
          <div className="flex items-start gap-2 rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-xs leading-relaxed text-destructive">
            <AlertTriangle className="mt-0.5 size-4 shrink-0" aria-hidden />
            <span>
              <b>السبب:</b> {errorMessage}
            </span>
          </div>
        )}

        {(phase === "form" || phase === "submitting") && (
          <div className="flex flex-col gap-3 py-1">
            <label className="flex flex-col gap-1">
              <span className="text-[11px] font-bold text-foreground">
                اسم الشركة <span className="text-destructive">*</span>
              </span>
              <Input
                value={name}
                onChange={(e) => setName(e.target.value)}
                disabled={phase === "submitting"}
                placeholder="المنصورة للتبريد"
                className="h-9 text-xs"
              />
            </label>

            <label className="flex flex-col gap-1">
              <span className="text-[11px] font-bold text-foreground">
                الاسم المختصر{" "}
                <span className="text-[10px] font-semibold text-muted-foreground">
                  اختياري
                </span>
              </span>
              <Input
                value={slug}
                onChange={(e) => setSlug(e.target.value)}
                disabled={phase === "submitting"}
                placeholder="mansoura-cooling"
                className="h-9 text-xs"
              />
              <span className="text-[10px] text-muted-foreground">
                حروف لاتينية وأرقام. الاسم العربي لوحده مش بيولّد سلَج، فلو
                سِبته فاضي هيتولّد معرّف عشوائي.
              </span>
            </label>

            <div className="flex flex-col gap-1">
              <span className="text-[11px] font-bold text-foreground">
                المالك <span className="text-destructive">*</span>
              </span>
              {owner ? (
                <div className="flex items-center gap-2 rounded-md border border-input bg-background px-2 py-1.5">
                  <span className="flex size-6 items-center justify-center rounded-full bg-muted text-[9px] font-extrabold text-muted-foreground">
                    {(owner.full_name || owner.email).slice(0, 2)}
                  </span>
                  <span className="flex flex-col">
                    <span className="text-[11.5px] font-bold text-foreground">
                      {owner.full_name || "بلا اسم"}
                    </span>
                    <span className="text-[10px] text-muted-foreground">
                      {owner.email}
                    </span>
                  </span>
                  <button
                    type="button"
                    onClick={() => setOwner(null)}
                    disabled={phase === "submitting"}
                    className="ms-auto text-muted-foreground hover:text-foreground"
                    aria-label="تغيير المالك"
                  >
                    <X className="size-3.5" aria-hidden />
                  </button>
                </div>
              ) : (
                <>
                  <div className="relative">
                    <Search
                      className="pointer-events-none absolute end-2.5 top-1/2 size-4 -translate-y-1/2 text-muted-foreground"
                      aria-hidden
                    />
                    <Input
                      value={ownerQuery}
                      onChange={(e) => setOwnerQuery(e.target.value)}
                      disabled={phase === "submitting"}
                      placeholder="ابحث بالاسم أو البريد أو الهاتف…"
                      className="h-9 pe-8 text-xs"
                    />
                  </div>
                  <div className="max-h-36 overflow-auto rounded-md border border-input">
                    {searching && (
                      <p className="px-2 py-2 text-[10.5px] text-muted-foreground">
                        بيبحث…
                      </p>
                    )}
                    {!searching && candidates.length === 0 && (
                      <p className="px-2 py-2 text-[10.5px] text-muted-foreground">
                        مفيش حسابات مطابقة. المالك لازم يكون حساب موجود على
                        المنصة.
                      </p>
                    )}
                    {!searching &&
                      candidates.map((c) => (
                        <button
                          key={c.id}
                          type="button"
                          onClick={() => setOwner(c)}
                          className={cn(
                            "flex w-full items-center gap-2 px-2 py-1.5 text-start hover:bg-accent",
                          )}
                        >
                          <span className="flex size-6 items-center justify-center rounded-full bg-muted text-[9px] font-extrabold text-muted-foreground">
                            {(c.full_name || c.email).slice(0, 2)}
                          </span>
                          <span className="flex flex-col">
                            <span className="text-[11.5px] font-bold text-foreground">
                              {c.full_name || "بلا اسم"}
                            </span>
                            <span className="text-[10px] text-muted-foreground">
                              {c.email}
                            </span>
                          </span>
                        </button>
                      ))}
                  </div>
                  <span className="text-[10px] text-muted-foreground">
                    حسابات موجودة بس: بريد مؤكد، ومش تابع لشركة، ومش مالك منصة.
                  </span>
                </>
              )}
            </div>

            <label className="flex w-40 flex-col gap-1">
              <span className="text-[11px] font-bold text-foreground">
                مدة التجربة
              </span>
              <Input
                value={trialDays}
                onChange={(e) =>
                  setTrialDays(e.target.value.replace(/[^0-9]/g, ""))
                }
                disabled={phase === "submitting"}
                inputMode="numeric"
                className="h-9 text-xs"
              />
              <span className="text-[10px] text-muted-foreground">
                من 0 لـ 90.
              </span>
            </label>
          </div>
        )}

        <DialogFooter className="items-center gap-2">
          {phase === "form" && (
            <>
              <span className="me-auto text-[10px] text-muted-foreground">
                مفيش دعوة بالبريد في الخطوة دي
              </span>
              <Button
                variant="outline"
                size="sm"
                onClick={() => onOpenChange(false)}
              >
                إلغاء
              </Button>
              <Button size="sm" disabled={!canSubmit} onClick={submit}>
                إنشاء الشركة
              </Button>
            </>
          )}
          {phase === "submitting" && (
            <>
              <span className="me-auto text-[10px] text-muted-foreground">
                المعاملة واحدة — يا بتخلص كلها يا مفيش حاجة بتتسجل
              </span>
              <Button size="sm" disabled>
                بنجهّز…
              </Button>
            </>
          )}
          {phase === "error" && (
            <>
              <Button
                variant="outline"
                size="sm"
                onClick={() => onOpenChange(false)}
              >
                إغلاق
              </Button>
              <Button size="sm" onClick={() => setPhase("form")}>
                رجوع للتعديل
              </Button>
            </>
          )}
          {phase === "success" && (
            <>
              <Button
                variant="outline"
                size="sm"
                onClick={() => onOpenChange(false)}
              >
                إغلاق
              </Button>
              <Button size="sm" onClick={() => onOpenChange(false)}>
                فتح الشركة
              </Button>
            </>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

export default CreateCompanyDialog;
