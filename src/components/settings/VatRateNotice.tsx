/**
 * تنبيه معدل ضريبة القيمة المضافة.
 *
 * القاعدة بترفض أي فاتورة لشركة من غير معدل (VAT_RATE_NOT_SET)، والشركات
 * الموجودة اتعبّت ١٤ كافتراض تشغيلي — والتنبيه ده هو الطريقة اللي المستخدم
 * يعرف بيها إن الرقم مفترض وإنه محتاج يأكده أو يغيّره.
 */
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useNavigate } from "@/lib/router-compat";

interface Row {
  id: string;
  vat_rate: number | null;
  vat_rate_confirmed_at: string | null;
}

export function VatRateNotice() {
  const queryClient = useQueryClient();
  const navigate = useNavigate();

  const { data } = useQuery({
    queryKey: ["company-settings"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("company_settings")
        .select("id, vat_rate, vat_rate_confirmed_at")
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data as Row | null;
    },
  });

  const confirm = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from("company_settings")
        .update({ vat_rate_confirmed_at: new Date().toISOString() })
        .eq("id", id);
      if (error) throw error;
    },
    onSuccess: () =>
      queryClient.invalidateQueries({ queryKey: ["company-settings"] }),
  });

  if (!data) return null;

  if (data.vat_rate === null || data.vat_rate === undefined) {
    return (
      <div
        role="alert"
        className="mb-3 rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-sm text-destructive flex flex-wrap items-center gap-x-3 gap-y-1"
      >
        <span className="font-semibold">معدل الضريبة مش محدد.</span>
        <span>مفيش فاتورة هتتصدر لحد ما تحدد المعدل في إعدادات الشركة.</span>
        <button
          type="button"
          onClick={() => navigate("/settings")}
          className="underline font-medium"
        >
          حدد المعدل
        </button>
      </div>
    );
  }

  if (!data.vat_rate_confirmed_at) {
    return (
      <div
        role="status"
        className="mb-3 rounded-md border border-amber-300 bg-amber-50 px-3 py-2 text-sm text-amber-900 flex flex-wrap items-center gap-x-3 gap-y-1"
      >
        <span className="font-semibold">
          معدل الضريبة المسجل {data.vat_rate}%.
        </span>
        <span>الرقم ده افتراضي محفوظ من النظام — أكد إنه صح لشركتك.</span>
        <button
          type="button"
          onClick={() => confirm.mutate(data.id)}
          disabled={confirm.isPending}
          className="rounded border border-amber-400 bg-white px-2 py-0.5 font-medium disabled:opacity-50"
        >
          المعدل صح
        </button>
        <button
          type="button"
          onClick={() => navigate("/settings")}
          className="underline"
        >
          تعديل
        </button>
      </div>
    );
  }

  return null;
}
