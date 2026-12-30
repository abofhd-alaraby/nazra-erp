import { useJournalEntries, usePostJournal } from "@/hooks/accounting";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { useAuth } from "@/hooks/useAuth";
import { CheckCircle, Clock, FileText, Send } from "@/ui/icons";
import { formatDate, formatNumber, formatMoney } from "@/lib/format";

interface JournalDetailDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  journal: {
    id: string;
    journal_number: string;
    journal_date: string;
    description: string | null;
    is_posted: boolean | null;
    total_debit: number | null;
    total_credit: number | null;
  } | null;
}

const JournalDetailDialog = ({
  open,
  onOpenChange,
  journal,
}: JournalDetailDialogProps) => {
  const { userRole } = useAuth();
  const canPost = userRole === "admin" || userRole === "accountant";

  const { data: entries = [] } = useJournalEntries(journal?.id);

  const postMutation = usePostJournal();

  const handlePost = () => {
    if (!journal) return;
    postMutation.mutate(journal.id, {
      onSuccess: () => onOpenChange(false),
    });
  };

  if (!journal) return null;

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-3xl">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-3">
            <FileText className="h-5 w-5" />
            قيد رقم {journal.journal_number}
          </DialogTitle>
        </DialogHeader>

        <div className="space-y-6">
          {/* Journal Header */}
          <div className="grid grid-cols-2 gap-4 p-4 rounded-lg bg-muted/50">
            <div>
              <p className="text-sm text-muted-foreground">التاريخ</p>
              <p className="font-medium">
                {formatDate(new Date(journal.journal_date))}
              </p>
            </div>
            <div>
              <p className="text-sm text-muted-foreground">الحالة</p>
              <Badge
                className={
                  journal.is_posted
                    ? "bg-success/10 text-success"
                    : "bg-warning/10 text-warning"
                }
              >
                {journal.is_posted ? (
                  <>
                    <CheckCircle className="h-4 w-4 ms-1" />
                    مرحّل
                  </>
                ) : (
                  <>
                    <Clock className="h-4 w-4 ms-1" />
                    مسودة
                  </>
                )}
              </Badge>
            </div>
            <div className="col-span-2">
              <p className="text-sm text-muted-foreground">البيان</p>
              <p className="font-medium">{journal.description}</p>
            </div>
          </div>

          {/* Entries Table */}
          <div className="border rounded-lg overflow-hidden">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>الحساب</TableHead>
                  <TableHead>مدين</TableHead>
                  <TableHead>دائن</TableHead>
                  <TableHead>الملاحظات</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {entries.map((entry) => (
                  <TableRow key={entry.id}>
                    <TableCell>
                      <span className="font-mono text-sm">
                        {entry.chart_of_accounts?.code}
                      </span>
                      <span className="me-2">
                        {entry.chart_of_accounts?.name}
                      </span>
                    </TableCell>
                    <TableCell className="font-mono">
                      {Number(entry.debit_amount) > 0
                        ? formatNumber(Number(entry.debit_amount))
                        : "-"}
                    </TableCell>
                    <TableCell className="font-mono">
                      {Number(entry.credit_amount) > 0
                        ? formatNumber(Number(entry.credit_amount))
                        : "-"}
                    </TableCell>
                    <TableCell className="text-sm text-muted-foreground">
                      {entry.memo || "-"}
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>

          {/* Totals */}
          <div className="flex justify-end gap-8 p-4 rounded-lg bg-muted">
            <div>
              <span className="text-sm text-muted-foreground">
                إجمالي المدين:
              </span>
              <span className="font-bold font-mono me-2">
                {formatMoney(Number(journal.total_debit))}
              </span>
            </div>
            <div>
              <span className="text-sm text-muted-foreground">
                إجمالي الدائن:
              </span>
              <span className="font-bold font-mono me-2">
                {formatMoney(Number(journal.total_credit))}
              </span>
            </div>
          </div>
        </div>

        <DialogFooter>
          <Button variant="outline" onClick={() => onOpenChange(false)}>
            إغلاق
          </Button>
          {canPost && !journal.is_posted && (
            <Button onClick={handlePost} disabled={postMutation.isPending}>
              <Send className="h-4 w-4 ms-2" />
              ترحيل القيد
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
};

export default JournalDetailDialog;
