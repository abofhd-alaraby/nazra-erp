import { useState, useMemo, useEffect } from "react";
import { useQuery } from "@tanstack/react-query";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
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
} from "@/components/ui/table";
import { Skeleton } from "@/components/ui/skeleton";
import { Printer, Calendar, ChevronLeft, ChevronRight } from "@/ui/icons";
import { keepPreviousData } from "@tanstack/react-query";
import { generateStatementPdf } from "@/lib/statementPdfGenerator";
import { toast } from "sonner";
import { customerRepository } from "@/application/queries/customers";
import { statementBalances } from "@/lib/finance/statementPresentation";
import { useAuth } from "@/hooks/useAuth";
import { formatDate, formatNumber, formatMoney } from "@/lib/format";

interface StatementOfAccountProps {
  customerName: string;
  customerId: string;
}

interface StatementRow {
  entry_date: string;
  entry_type: string;
  reference: string;
  debit: number;
  credit: number;
  running_balance: number;
  status: string;
}

const PAGE_SIZE = 20;

const StatementOfAccount = ({
  customerName,
  customerId,
}: StatementOfAccountProps) => {
  const { user } = useAuth();
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
  const [isPrinting, setIsPrinting] = useState(false);
  const [currentPage, setCurrentPage] = useState(1);

  // Server-side statement via RPC — no 500 record limit
  // The read is named so a failure can be shown as a failure. Without this the
  // three summary boxes render 0.00 for a statement that never loaded, which
  // reads as "this customer owes nothing".
  const statementQuery = useQuery({
    queryKey: ["customer-statement", customerId, dateFrom, dateTo],
    queryFn: (): Promise<StatementRow[]> =>
      customerRepository.getStatement(customerId, {
        dateFrom: dateFrom || undefined,
        dateTo: dateTo || undefined,
      }),
    enabled: !!customerId,
    staleTime: 60000,
    placeholderData: keepPreviousData,
  });
  const statementData = statementQuery.data ?? [];
  const {
    isPending,
    isFetching,
    error: statementError,
    refetch: refetchStatement,
  } = statementQuery;

  useEffect(() => {
    setCurrentPage(1);
  }, [dateFrom, dateTo]);

  const totalPages = Math.ceil(statementData.length / PAGE_SIZE);
  const pagedData = statementData.slice(
    (currentPage - 1) * PAGE_SIZE,
    currentPage * PAGE_SIZE,
  );

  const totalDebit = useMemo(
    () => statementData.reduce((sum, e) => sum + e.debit, 0),
    [statementData],
  );
  const totalCredit = useMemo(
    () => statementData.reduce((sum, e) => sum + e.credit, 0),
    [statementData],
  );
  const { opening: openingBalance, closing: finalBalance } =
    statementBalances(statementData);

  const handlePrint = async () => {
    setIsPrinting(true);
    try {
      // Fetch customer details for the PDF header
      const customer = await customerRepository.findById(customerId);

      const address = [customer?.governorate, customer?.city]
        .filter(Boolean)
        .join(" - ");

      await generateStatementPdf({
        partyType: "customer",
        partyName: customerName,
        partyPhone: customer?.phone,
        partyTaxNumber: customer?.tax_number,
        partyAddress: address || null,
        dateFrom: dateFrom || undefined,
        dateTo: dateTo || undefined,
        openingBalance,
        printedBy:
          typeof user?.user_metadata?.full_name === "string" &&
          user.user_metadata.full_name.trim()
            ? user.user_metadata.full_name
            : user?.email,
        entries: statementData,
      });
      toast.success("تم تصدير كشف الحساب بنجاح");
    } catch (e) {
      toast.error("حدث خطأ أثناء تصدير كشف الحساب");
    } finally {
      setIsPrinting(false);
    }
  };

  const getTypeBadgeVariant = (type: string) => {
    if (type === "فاتورة") return "default";
    if (type === "مرتجع") return "outline";
    return "secondary";
  };

  // A statement that failed to load is not a statement with no movements: show
  // the failure and a retry instead of three zeros.
  if (statementError) {
    return (
      <Card>
        <CardHeader className="flex flex-row items-center justify-between">
          <CardTitle className="flex items-center gap-2">
            <Calendar className="h-5 w-5" />
            كشف الحساب
          </CardTitle>
        </CardHeader>
        <CardContent>
          <ListErrorState
            error={statementError}
            onRetry={() => {
              void refetchStatement();
            }}
          />
        </CardContent>
      </Card>
    );
  }

  return (
    <Card>
      <CardHeader className="flex flex-row items-center justify-between">
        <CardTitle className="flex items-center gap-2">
          <Calendar className="h-5 w-5" />
          كشف الحساب
        </CardTitle>
        <Button
          variant="outline"
          size="sm"
          onClick={handlePrint}
          disabled={isPrinting || isPending}
        >
          {isPrinting ? (
            <span className="h-4 w-4 ms-2 animate-spin border-2 border-current border-t-transparent rounded-full" />
          ) : (
            <Printer className="h-4 w-4 ms-2" />
          )}
          تصدير PDF
        </Button>
      </CardHeader>
      <CardContent className="space-y-4">
        {/* Summary */}
        <div className="grid grid-cols-3 gap-4">
          <div className="text-center p-3 rounded-lg bg-destructive/10">
            <p className="text-sm text-muted-foreground">إجمالي مدين</p>
            <p className="text-lg font-bold text-destructive">
              {formatMoney(totalDebit)}
            </p>
          </div>
          <div className="text-center p-3 rounded-lg bg-success/10">
            <p className="text-sm text-muted-foreground">إجمالي دائن</p>
            <p className="text-lg font-bold text-success">
              {formatMoney(totalCredit)}
            </p>
          </div>
          <div
            className={`text-center p-3 rounded-lg ${finalBalance > 0 ? "bg-destructive/10" : "bg-success/10"}`}
          >
            <p className="text-sm text-muted-foreground">الرصيد النهائي</p>
            <p
              className={`text-lg font-bold ${finalBalance > 0 ? "text-destructive" : "text-success"}`}
            >
              {formatNumber(finalBalance)} ج.م
            </p>
          </div>
        </div>

        {/* Quick range chips — موبايل بالأخص */}
        <div
          className="flex items-center gap-1.5 overflow-x-auto -mx-1 px-1 pb-1"
          data-h-scroll
        >
          {[
            { key: "all", label: "الكل", days: null },
            { key: "7", label: "آخر 7 أيام", days: 7 },
            { key: "30", label: "آخر 30 يوم", days: 30 },
            { key: "90", label: "آخر 90 يوم", days: 90 },
          ].map((r) => {
            const isActive =
              r.days == null
                ? !dateFrom && !dateTo
                : (() => {
                    const d = new Date();
                    d.setDate(d.getDate() - r.days);
                    return dateFrom === d.toISOString().slice(0, 10) && !dateTo;
                  })();
            return (
              <button
                key={r.key}
                type="button"
                onClick={() => {
                  if (r.days == null) {
                    setDateFrom("");
                    setDateTo("");
                  } else {
                    const d = new Date();
                    d.setDate(d.getDate() - r.days);
                    setDateFrom(d.toISOString().slice(0, 10));
                    setDateTo("");
                  }
                }}
                className={
                  "shrink-0 inline-flex items-center px-3 min-h-9 rounded-full text-xs font-medium border transition-colors " +
                  (isActive
                    ? "bg-primary text-primary-foreground border-primary"
                    : "bg-card text-foreground/80 border-border hover:bg-muted")
                }
              >
                {r.label}
              </button>
            );
          })}
        </div>

        {/* Date Filters */}
        <div className="flex gap-3">
          <div className="flex-1">
            <label className="text-sm text-muted-foreground">من تاريخ</label>
            <Input
              type="date"
              value={dateFrom}
              onChange={(e) => setDateFrom(e.target.value)}
            />
          </div>
          <div className="flex-1">
            <label className="text-sm text-muted-foreground">إلى تاريخ</label>
            <Input
              type="date"
              value={dateTo}
              onChange={(e) => setDateTo(e.target.value)}
            />
          </div>
        </div>

        {/* Subtle refetch bar — appears only when data is already shown */}
        {isFetching && !isPending && (
          <div
            className="h-0.5 w-full overflow-hidden rounded bg-muted"
            aria-hidden="true"
          >
            <div className="h-full w-full bg-primary/60 animate-pulse" />
          </div>
        )}

        {/* Table */}
        {isPending ? (
          <div className="py-2" aria-busy="true" aria-live="polite">
            {/* Desktop skeleton */}
            <div className="hidden md:block space-y-2">
              <div className="grid grid-cols-7 gap-3 px-2">
                {Array.from({ length: 7 }).map((_, i) => (
                  <Skeleton key={i} className="h-4" />
                ))}
              </div>
              {Array.from({ length: 6 }).map((_, r) => (
                <div
                  key={r}
                  className="grid grid-cols-7 gap-3 px-2 py-2 border-b border-border/50"
                >
                  {Array.from({ length: 7 }).map((_, c) => (
                    <Skeleton key={c} className="h-5" />
                  ))}
                </div>
              ))}
            </div>
            {/* Mobile skeleton */}
            <div className="md:hidden space-y-2">
              {Array.from({ length: 5 }).map((_, i) => (
                <div
                  key={i}
                  className="rounded-lg border bg-card p-3 space-y-2"
                >
                  <div className="flex items-center justify-between">
                    <Skeleton className="h-4 w-16" />
                    <Skeleton className="h-3 w-20" />
                  </div>
                  <Skeleton className="h-4 w-3/4" />
                  <div className="flex items-center justify-between">
                    <Skeleton className="h-3 w-24" />
                    <Skeleton className="h-3 w-16" />
                  </div>
                </div>
              ))}
            </div>
          </div>
        ) : statementData.length === 0 ? (
          <div className="text-center py-8 text-muted-foreground">
            لا توجد حركات في الفترة المحددة
          </div>
        ) : (
          <>
            {/* Desktop: table */}
            <div className="overflow-x-auto hidden md:block">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>التاريخ</TableHead>
                    <TableHead>النوع</TableHead>
                    <TableHead>المرجع</TableHead>
                    <TableHead>مدين</TableHead>
                    <TableHead>دائن</TableHead>
                    <TableHead>الرصيد</TableHead>
                    <TableHead>الحالة</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {pagedData.map((entry, i) => (
                    <TableRow key={i}>
                      <TableCell className="text-sm">
                        {formatDate(new Date(entry.entry_date))}
                      </TableCell>
                      <TableCell>
                        <Badge variant={getTypeBadgeVariant(entry.entry_type)}>
                          {entry.entry_type}
                        </Badge>
                      </TableCell>
                      <TableCell className="font-medium">
                        {entry.reference}
                      </TableCell>
                      <TableCell
                        className={
                          entry.debit > 0
                            ? "text-destructive font-medium"
                            : "text-muted-foreground"
                        }
                      >
                        {entry.debit > 0 ? formatNumber(entry.debit) : "-"}
                      </TableCell>
                      <TableCell
                        className={
                          entry.credit > 0
                            ? "text-success font-medium"
                            : "text-muted-foreground"
                        }
                      >
                        {entry.credit > 0 ? formatNumber(entry.credit) : "-"}
                      </TableCell>
                      <TableCell
                        className={`font-bold ${entry.running_balance > 0 ? "text-destructive" : "text-success"}`}
                      >
                        {formatNumber(entry.running_balance)}
                      </TableCell>
                      <TableCell>
                        <Badge
                          variant={
                            entry.status === "مسدد" || entry.status === "معتمد"
                              ? "default"
                              : "secondary"
                          }
                        >
                          {entry.status}
                        </Badge>
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </div>

            {/* Mobile: card list */}
            <div className="md:hidden space-y-2">
              {pagedData.map((entry, i) => (
                <div
                  key={i}
                  className="rounded-lg border bg-card p-3 space-y-1.5"
                >
                  <div className="flex items-center justify-between gap-2">
                    <Badge
                      variant={getTypeBadgeVariant(entry.entry_type)}
                      className="text-3xs"
                    >
                      {entry.entry_type}
                    </Badge>
                    <span className="text-2xs text-muted-foreground">
                      {formatDate(new Date(entry.entry_date))}
                    </span>
                  </div>
                  <div className="text-sm font-medium truncate">
                    {entry.reference}
                  </div>
                  <div className="flex items-center justify-between text-xs">
                    <div className="flex gap-3">
                      {entry.debit > 0 && (
                        <span className="text-destructive font-semibold">
                          مدين {formatNumber(entry.debit)}
                        </span>
                      )}
                      {entry.credit > 0 && (
                        <span className="text-success font-semibold">
                          دائن {formatNumber(entry.credit)}
                        </span>
                      )}
                    </div>
                    <span
                      className={`font-bold ${entry.running_balance > 0 ? "text-destructive" : "text-success"}`}
                    >
                      {formatNumber(entry.running_balance)}
                    </span>
                  </div>
                </div>
              ))}
            </div>

            {/* Pagination */}
            {totalPages > 1 && (
              <div className="flex items-center justify-between pt-2">
                <span className="text-sm text-muted-foreground">
                  {statementData.length} حركة — صفحة {currentPage} من{" "}
                  {totalPages}
                </span>
                <div className="flex gap-1">
                  <Button
                    variant="outline"
                    size="icon"
                    className="h-8 w-8"
                    disabled={currentPage <= 1}
                    onClick={() => setCurrentPage((p) => p - 1)}
                  >
                    <ChevronRight className="h-4 w-4" />
                  </Button>
                  <Button
                    variant="outline"
                    size="icon"
                    className="h-8 w-8"
                    disabled={currentPage >= totalPages}
                    onClick={() => setCurrentPage((p) => p + 1)}
                  >
                    <ChevronLeft className="h-4 w-4" />
                  </Button>
                </div>
              </div>
            )}
          </>
        )}
      </CardContent>
    </Card>
  );
};

export default StatementOfAccount;
