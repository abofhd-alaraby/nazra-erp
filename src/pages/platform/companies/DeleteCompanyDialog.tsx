/**
 * حوار أرشفة شركة — بيقول الحقيقة قبل التأكيد.
 *
 * الأرشفة هي المسار الوحيد: مفيش حذف فعلي. `platform_tenant_archive_preview`
 * بترجّع حجم اللي هيختفي (business_rows و structure_rows)، و
 * `platform_archive_tenant` بتخفي الشركة من القائمة وبتسيب كل صف مكانه.
 * التأكيد بكتابة اسم الشركة بالظبط — الحارس في القاعدة كمان مش في الواجهة بس.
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
import { AlertTriangle, Archive } from "@/ui/icons";
import { supabase } from "@/integrations/supabase/client";
import type { CompanyRow } from "./types";

interface DeleteCompanyDialogProps {
  company: CompanyRow | null;
  onOpenChange: (open: boolean) => void;
  onDone?: () => void;
}

interface Preview {
  company: string;
  already_archived: boolean;
  business_rows: number;
  structure_rows: number;
  business: Record<string, number>;
  structure: Record<string, number>;
}

export function DeleteCompanyDialog({
  company,
  onOpenChange,
  onDone,
}: DeleteCompanyDialogProps) {
  const [preview, setPreview] = useState<Preview | null>(null);
  const [loading, setLoading] = useState(false);
  const [typed, setTyped] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    if (!company) return;
    setTyped("");
    setError("");
    setPreview(null);
    setLoading(true);
    void supabase
      .rpc(
        "platform_tenant_archive_preview" as never,
        { _tenant_id: company.id } as never,
      )
      .then(({ data, error: rpcError }) => {
        setLoading(false);
        if (rpcError) {
          setError("مقدرناش نقرا حجم الشركة. مفيش حاجة اتغيرت.");
          return;
        }
        setPreview(data as unknown as Preview);
      });
  }, [company]);

  async function confirm() {
    if (!company) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc(
      "platform_archive_tenant" as never,
      {
        _tenant_id: company.id,
        _confirm_name: typed,
      } as never,
    );
    setBusy(false);
    if (rpcError) {
      setError(
        `${rpcError.message ?? ""}`.includes("NAME_MISMATCH")
          ? "الاسم مش مطابق. اكتبه زي ما هو بالظبط."
          : "الأرشفة ماحصلت. مفيش حاجة اتغيرت.",
      );
      return;
    }
    onDone?.();
    onOpenChange(false);
  }

  const counts = preview ? Object.entries(preview.business).slice(0, 6) : [];

  return (
    <Dialog
      open={company !== null}
      onOpenChange={(next) => !busy && onOpenChange(next)}
    >
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <Archive className="size-5 text-warning" aria-hidden />
            أرشفة الشركة
          </DialogTitle>
          <DialogDescription>
            {loading
              ? "بنشوف الشركة فيها بيانات ولا لأ…"
              : "الشركة هتختفي من القائمة وبياناتها تفضل زي ما هي، وتقدر ترجّعها بأمر واحد. مفيش أي صف بيتحذف."}
          </DialogDescription>
        </DialogHeader>

        {preview && (
          <div className="flex flex-col gap-2 py-1">
            <div className="rounded-md border border-border bg-muted/40 px-3 py-2 text-2xs leading-relaxed text-foreground">
              <div className="mb-1 font-bold">
                {preview.business_rows} صف شغل في{" "}
                {Object.keys(preview.business).length} جدول، و
                {preview.structure_rows} صف تجهيز — كلهم هيفضلوا مكانهم:
              </div>
              <div className="flex flex-wrap gap-x-3 gap-y-1 text-muted-foreground">
                {counts.map(([table, n]) => (
                  <span key={table}>
                    {table} <b className="font-bold text-foreground">{n}</b>
                  </span>
                ))}
                {Object.keys(preview.business).length > 6 && (
                  <span>وغيرها…</span>
                )}
                <span className="text-muted-foreground/80">
                  (اللي بيتغير حاجة واحدة: الشركة بتختفي من القائمة.)
                </span>
              </div>
            </div>

            <label className="flex flex-col gap-1">
              <span className="text-2xs font-bold text-foreground">
                اكتب اسم الشركة للتأكيد:{" "}
                <span className="text-muted-foreground">{preview.company}</span>
              </span>
              <Input
                value={typed}
                onChange={(e) => setTyped(e.target.value)}
                disabled={busy}
                className="h-9 text-xs"
              />
            </label>
          </div>
        )}

        {error && (
          <div className="flex items-start gap-2 rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-xs text-destructive">
            <AlertTriangle className="mt-0.5 size-4 shrink-0" aria-hidden />
            <span>{error}</span>
          </div>
        )}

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
            disabled={busy || !preview || typed.trim() !== preview.company}
            onClick={confirm}
          >
            {busy ? "بيتنفذ…" : "أرشفة"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

export default DeleteCompanyDialog;
