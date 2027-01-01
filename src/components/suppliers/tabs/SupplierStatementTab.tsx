import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { supplierRepository } from "@/application/queries/suppliers";
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CardDescription,
} from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Badge } from "@/components/ui/badge";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  TableFooter,
} from "@/components/ui/table";
import { Printer, Filter, Loader2, FileText } from "@/ui/icons";
import { generateStatementPdf } from "@/lib/statementPdfGenerator";
import { useToast } from "@/hooks/use-toast";
import { statementBalances } from "@/lib/finance/statementPresentation";
import { useAuth } from "@/hooks/useAuth";
import { formatDate, formatNumber } from "@/lib/format";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

interface SupplierStatementTabProps {
  supplierId: string;
  supplierName: string;
}

interface StatementEntry {
  entry_date: string;
  entry_type: string;
  reference: string;
  debit: number;
  credit: number;
  running_balance: number;
  status: string;
}

const SupplierStatementTab = ({
  supplierId,
  supplierName,
}: SupplierStatementTabProps) => {
  const { toast } = useToast();
  const { user } = useAuth();
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
  const [isPrinting, setIsPrinting] = useState(false);

  const { data: entries = [], isLoading } = useQuery({
    queryKey: ["supplier-statement", supplierId, dateFrom, dateTo],
    queryFn: () =>
      supplierRepository.getStatement(supplierId, {
        dateFrom: dateFrom || undefined,
        dateTo: dateTo || undefined,
      }) as Promise<StatementEntry[]>,
  });

  const totalDebit = entries.reduce((s, e) => s + Number(e.debit), 0);
  const totalCredit = entries.reduce((s, e) => s + Number(e.credit), 0);
  const { opening: openingBalance, closing: finalBalance } =
    statementBalances(entries);

  const handlePrint = async () => {
    setIsPrinting(true);
    try {
      const supplier = await supplierRepository.findById(supplierId);

      await generateStatementPdf({
        partyType: "supplier",
        partyName: supplierName,
        partyPhone: supplier?.phone,
        partyTaxNumber: supplier?.tax_number,
        partyAddress: supplier?.address,
        dateFrom: dateFrom || undefined,
        dateTo: dateTo || undefined,
        openingBalance,
        printedBy:
          typeof user?.user_metadata?.full_name === "string" &&
          user.user_metadata.full_name.trim()
            ? user.user_metadata.full_name
            : user?.email,
        entries,
      });
      toast({ title: "تم تصدير كشف الحساب" });
    } catch {
      toast({ title: "حدث خطأ في التصدير", variant: "destructive" });
    } finally {
      setIsPrinting(false);
    }
  };

  return (
    <Card>
      <CardHeader>
        <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
          <div>
            <CardTitle className="flex items-center gap-2">
              <FileText className="h-5 w-5" />
              كشف الحساب
            </CardTitle>
            <CardDescription>عرض تفاعلي لجميع حركات المورد</CardDescription>
          </div>
          <Button
            size="sm"
            variant="outline"
            onClick={handlePrint}
            disabled={isPrinting || entries.length === 0}
            className="gap-2"
          >
            {isPrinting ? (
              <Loader2 className="h-4 w-4 animate-spin" />
            ) : (
              <Printer className="h-4 w-4" />
            )}
            طباعة PDF
          </Button>
        </div>
        <div className="flex items-center gap-2 mt-3 flex-wrap">
          <Filter className="h-4 w-4 text-muted-foreground" />
          <Input
            type="date"
            value={dateFrom}
            onChange={(e) => setDateFrom(e.target.value)}
            className="w-auto h-8 text-xs"
            placeholder="من"
          />
          <span className="text-muted-foreground text-xs">إلى</span>
          <Input
            type="date"
            value={dateTo}
            onChange={(e) => setDateTo(e.target.value)}
            className="w-auto h-8 text-xs"
            placeholder="إلى"
          />
          {(dateFrom || dateTo) && (
            <Button
              variant="ghost"
              size="sm"
              className="h-8 text-xs"
              onClick={() => {
                setDateFrom("");
                setDateTo("");
              }}
            >
              مسح
            </Button>
          )}
        </div>
      </CardHeader>
      <CardContent>
        {isLoading ? (
          <div className="flex justify-center py-12">
            <Loader2 className="h-6 w-6 animate-spin text-muted-foreground" />
          </div>
        ) : entries.length === 0 ? (
          <p className="text-center text-muted-foreground py-8">
            لا توجد حركات في هذه الفترة
          </p>
        ) : (
          <div className="overflow-auto">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>التاريخ</TableHead>
                  <TableHead>النوع</TableHead>
                  <TableHead>المرجع</TableHead>
                  <TableHead className="text-end">مدين</TableHead>
                  <TableHead className="text-end">دائن</TableHead>
                  <TableHead className="text-end">الرصيد</TableHead>
                  <TableHead>الحالة</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {entries.map((entry, i) => (
                  <TableRow key={i}>
                    <TableCell className="text-xs">
                      {formatDate(entry.entry_date)}
                    </TableCell>
                    <TableCell>
                      <Badge
                        variant={
                          entry.entry_type === "دفعة" ? "default" : "secondary"
                        }
                        className="text-3xs"
                      >
                        {entry.entry_type}
                      </Badge>
                    </TableCell>
                    <TableCell className="font-mono text-xs">
                      {entry.reference}
                    </TableCell>
                    <TableCell
                      className={`text-end font-medium ${Number(entry.debit) > 0 ? "text-destructive-text" : ""}`}
                    >
                      {Number(entry.debit) > 0
                        ? formatNumber(Number(entry.debit))
                        : "-"}
                    </TableCell>
                    <TableCell
                      className={`text-end font-medium ${Number(entry.credit) > 0 ? SURFACE_TONE_CLASS.success.text : ""}`}
                    >
                      {Number(entry.credit) > 0
                        ? formatNumber(Number(entry.credit))
                        : "-"}
                    </TableCell>
                    <TableCell
                      className={`text-end font-bold ${Number(entry.running_balance) > 0 ? SURFACE_TONE_CLASS.warning.text : SURFACE_TONE_CLASS.neutral.text}`}
                    >
                      {formatNumber(Number(entry.running_balance))}
                    </TableCell>
                    <TableCell className="text-xs">{entry.status}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
              <TableFooter>
                <TableRow className="font-bold">
                  <TableCell colSpan={3}>الإجمالي</TableCell>
                  <TableCell className="text-end text-destructive-text">
                    {formatNumber(totalDebit)}
                  </TableCell>
                  <TableCell
                    className={`text-end ${SURFACE_TONE_CLASS.success.text}`}
                  >
                    {formatNumber(totalCredit)}
                  </TableCell>
                  <TableCell
                    className={`text-end ${finalBalance > 0 ? SURFACE_TONE_CLASS.warning.text : SURFACE_TONE_CLASS.neutral.text}`}
                  >
                    {formatNumber(finalBalance)}
                  </TableCell>
                  <TableCell />
                </TableRow>
              </TableFooter>
            </Table>
          </div>
        )}
      </CardContent>
    </Card>
  );
};

export default SupplierStatementTab;
