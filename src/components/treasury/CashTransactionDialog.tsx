import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { useToast } from "@/hooks/use-toast";
import { logErrorSafely, getSafeErrorMessage } from "@/lib/errorHandler";
import { mapRepoError } from "@/lib/repositories/_base";
import { useRecordCashTransaction } from "@/hooks/treasury";
import { expenseRepository } from "@/application/queries/expenses";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  Form,
  FormControl,
  FormField,
  FormItem,
  FormLabel,
  FormMessage,
} from "@/components/ui/form";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Button } from "@/components/ui/button";
import { ArrowDownCircle, ArrowUpCircle } from "@/ui/icons";
import { formatNumber, formatMoney } from "@/lib/format";

const formSchema = z.object({
  amount: z.coerce.number().positive("المبلغ يجب أن يكون أكبر من صفر"),
  description: z.string().optional(),
});

type FormData = z.infer<typeof formSchema>;

interface CashRegister {
  id: string;
  name: string;
  current_balance: number;
}

interface CashTransactionDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  register: CashRegister;
  transactionType: "income" | "expense";
}

export function CashTransactionDialog({
  open,
  onOpenChange,
  register,
  transactionType,
}: CashTransactionDialogProps) {
  const { toast } = useToast();
  const isIncome = transactionType === "income";
  const recordMutation = useRecordCashTransaction();

  const form = useForm<FormData>({
    resolver: zodResolver(formSchema),
    defaultValues: { amount: 0, description: "" },
  });

  const onSubmit = async (data: FormData) => {
    const userId = await expenseRepository.getCurrentUserId();
    recordMutation.mutate(
      {
        registerId: register.id,
        transactionType,
        amount: Number(data.amount),
        description: data.description || null,
        userId,
      },
      {
        onSuccess: () => {
          toast({
            title: isIncome ? "تم الإيداع بنجاح" : "تم السحب بنجاح",
            description: `المبلغ: ${formatMoney(form.getValues("amount"))}`,
          });
          onOpenChange(false);
          form.reset();
        },
        onError: (error) => {
          logErrorSafely("CashTransactionDialog", error);
          const description = mapRepoError(
            error,
            getSafeErrorMessage(error),
          ).message;
          toast({ title: "حدث خطأ", description, variant: "destructive" });
        },
      },
    );
  };

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="sm:max-w-md">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            {isIncome ? (
              <>
                <ArrowDownCircle className="h-5 w-5 text-emerald-600 dark:text-emerald-400" />
                إيداع في {register.name}
              </>
            ) : (
              <>
                <ArrowUpCircle className="h-5 w-5 text-destructive" />
                سحب من {register.name}
              </>
            )}
          </DialogTitle>
        </DialogHeader>

        <div className="p-3 rounded-lg bg-muted mb-4">
          <p className="text-sm text-muted-foreground">الرصيد الحالي</p>
          <p className="text-2xl font-bold">
            {formatMoney(Number(register.current_balance))}
          </p>
        </div>

        <Form {...form}>
          <form onSubmit={form.handleSubmit(onSubmit)} className="space-y-4">
            <FormField
              control={form.control}
              name="amount"
              render={({ field }) => (
                <FormItem>
                  <FormLabel>المبلغ *</FormLabel>
                  <FormControl>
                    <Input
                      type="number"
                      placeholder="0"
                      {...field}
                      className="text-lg"
                    />
                  </FormControl>
                  <FormMessage />
                </FormItem>
              )}
            />

            <FormField
              control={form.control}
              name="description"
              render={({ field }) => (
                <FormItem>
                  <FormLabel>الوصف / السبب</FormLabel>
                  <FormControl>
                    <Textarea
                      placeholder={
                        isIncome
                          ? "مثال: إيراد مبيعات نقدية"
                          : "مثال: مصروفات يومية"
                      }
                      {...field}
                    />
                  </FormControl>
                  <FormMessage />
                </FormItem>
              )}
            />

            {form.watch("amount") > 0 && (
              <div className="p-3 rounded-lg border">
                <p className="text-sm text-muted-foreground">
                  الرصيد بعد العملية
                </p>
                <p
                  className={`text-xl font-bold ${
                    isIncome
                      ? "text-emerald-600 dark:text-emerald-400"
                      : Number(register.current_balance) -
                            form.watch("amount") <
                          0
                        ? "text-destructive"
                        : ""
                  }`}
                >
                  {formatNumber(
                    isIncome
                      ? Number(register.current_balance) +
                          Number(form.watch("amount"))
                      : Number(register.current_balance) -
                          Number(form.watch("amount")),
                  )}{" "}
                  ج.م
                </p>
              </div>
            )}

            <div className="flex gap-2 pt-4">
              <Button
                type="submit"
                className={`flex-1 ${isIncome ? "bg-emerald-600 hover:bg-emerald-700" : "bg-destructive hover:bg-destructive/90"}`}
                disabled={recordMutation.isPending}
              >
                {recordMutation.isPending
                  ? "جاري التنفيذ..."
                  : isIncome
                    ? "تأكيد الإيداع"
                    : "تأكيد السحب"}
              </Button>
              <Button
                type="button"
                variant="outline"
                onClick={() => onOpenChange(false)}
              >
                إلغاء
              </Button>
            </div>
          </form>
        </Form>
      </DialogContent>
    </Dialog>
  );
}
