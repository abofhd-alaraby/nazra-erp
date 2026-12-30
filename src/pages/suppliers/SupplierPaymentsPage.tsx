import { useState, useEffect } from "react";
import { useQuery } from "@tanstack/react-query";
import { useSearchParams } from "@/lib/router-compat";
import { supplierPaymentRepository } from "@/application/queries/supplier-payments";
import { listActiveSuppliersForSelect } from "@/application/queries/suppliers";
import { format } from "date-fns";
import { ar } from "date-fns/locale";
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
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Skeleton } from "@/components/ui/skeleton";
import SupplierPaymentDialog from "@/components/suppliers/SupplierPaymentDialog";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { EmptyState } from "@/components/shared/EmptyState";
import { Plus, Search, Wallet, Calendar, Building2 } from "@/ui/icons";
import { formatMoney } from "@/lib/format";
import { SURFACE_TONE_CLASS } from "@/ui/composites";

const paymentMethodLabels: Record<string, string> = {
  cash: "نقدي",
  bank_transfer: "تحويل بنكي",
  credit: "آجل",
  installment: "أقساط",
  advance_payment: "دفعة مقدمة",
};

export default function SupplierPaymentsPage() {
  const [searchQuery, setSearchQuery] = useState("");
  const [selectedSupplier, setSelectedSupplier] = useState<string>("all");
  const [dialogOpen, setDialogOpen] = useState(false);
  const [searchParams, setSearchParams] = useSearchParams();

  // Listen for URL action parameter to open dialog
  useEffect(() => {
    const action = searchParams.get("action");
    if (action === "new" || action === "create") {
      setDialogOpen(true);
      setSearchParams({}, { replace: true });
    }
  }, [searchParams, setSearchParams]);

  const {
    data: payments,
    isLoading: paymentsLoading,
    error: paymentsError,
    refetch: refetchPayments,
  } = useQuery({
    queryKey: ["supplier-payments"],
    queryFn: () => supplierPaymentRepository.list(),
  });

  const { data: suppliers } = useQuery({
    queryKey: ["suppliers-active-select"],
    queryFn: () => listActiveSuppliersForSelect(),
  });

  const filteredPayments = payments?.filter((payment) => {
    const matchesSearch =
      payment.payment_number
        .toLowerCase()
        .includes(searchQuery.toLowerCase()) ||
      payment.suppliers?.name
        ?.toLowerCase()
        .includes(searchQuery.toLowerCase()) ||
      payment.reference_number
        ?.toLowerCase()
        .includes(searchQuery.toLowerCase());

    const matchesSupplier =
      selectedSupplier === "all" || payment.supplier_id === selectedSupplier;

    return matchesSearch && matchesSupplier;
  });

  const totalPayments =
    filteredPayments?.reduce((sum, p) => sum + p.amount, 0) || 0;

  return (
    <div className="p-4 md:p-6 space-y-6">
      {/* Header */}
      <div className="flex flex-col md:flex-row md:items-center md:justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold">مدفوعات الموردين</h1>
          <p className="text-muted-foreground">
            إدارة ومتابعة المدفوعات للموردين
          </p>
        </div>
        <Button onClick={() => setDialogOpen(true)} className="gap-2">
          <Plus className="h-4 w-4" />
          تسجيل دفعة
        </Button>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <Card>
          <CardContent className="p-4">
            <div className="flex items-center gap-3">
              <div className="p-2 bg-success/10 rounded-lg">
                <Wallet className="h-5 w-5 text-success-text" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">
                  إجمالي المدفوعات
                </p>
                <p className="text-xl font-bold">
                  {formatMoney(totalPayments)}
                </p>
              </div>
            </div>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <div className="flex items-center gap-3">
              <div className="p-2 bg-info/10 rounded-lg">
                <Calendar className="h-5 w-5 text-info-text" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">عدد العمليات</p>
                <p className="text-xl font-bold">
                  {filteredPayments?.length || 0}
                </p>
              </div>
            </div>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <div className="flex items-center gap-3">
              <div className="p-2 bg-violet/10 rounded-lg">
                <Building2
                  className={`h-5 w-5 ${SURFACE_TONE_CLASS.violet.text}`}
                />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">
                  الموردين النشطين
                </p>
                <p className="text-xl font-bold">{suppliers?.length || 0}</p>
              </div>
            </div>
          </CardContent>
        </Card>
      </div>

      {/* Filters */}
      <Card>
        <CardContent className="p-4">
          <div className="flex flex-col md:flex-row gap-4">
            <div className="relative flex-1">
              <Search className="absolute start-3 top-1/2 transform -translate-y-1/2 h-4 w-4 text-muted-foreground" />
              <Input
                placeholder="بحث برقم الدفعة أو اسم المورد..."
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                className="pe-10"
              />
            </div>
            <Select
              value={selectedSupplier}
              onValueChange={setSelectedSupplier}
            >
              <SelectTrigger className="w-full md:w-[200px]">
                <SelectValue placeholder="جميع الموردين" />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="all">جميع الموردين</SelectItem>
                {suppliers?.map((supplier) => (
                  <SelectItem key={supplier.id} value={supplier.id}>
                    {supplier.name}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
        </CardContent>
      </Card>

      {/* Payments Table */}
      <Card>
        <CardHeader>
          <CardTitle>سجل المدفوعات</CardTitle>
        </CardHeader>
        <CardContent>
          {paymentsLoading ? (
            <div className="space-y-3">
              {[1, 2, 3, 4, 5].map((i) => (
                <Skeleton key={i} className="h-12 w-full" />
              ))}
            </div>
          ) : paymentsError ? (
            <ListErrorState
              error={paymentsError}
              onRetry={() => refetchPayments()}
            />
          ) : filteredPayments?.length === 0 ? (
            <EmptyState
              icon={Wallet}
              title={
                searchQuery || selectedSupplier !== "all"
                  ? "لا توجد نتائج"
                  : "لا توجد مدفوعات"
              }
              description={
                searchQuery || selectedSupplier !== "all"
                  ? "جرّب تعديل البحث أو الفلتر"
                  : "ابدأ بتسجيل أول دفعة لمورد"
              }
              action={
                searchQuery || selectedSupplier !== "all"
                  ? {
                      label: "مسح الفلاتر",
                      onClick: () => {
                        setSearchQuery("");
                        setSelectedSupplier("all");
                      },
                    }
                  : {
                      label: "تسجيل دفعة",
                      onClick: () => setDialogOpen(true),
                      icon: Plus,
                    }
              }
            />
          ) : (
            <div className="overflow-x-auto">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>رقم الدفعة</TableHead>
                    <TableHead>المورد</TableHead>
                    <TableHead>المبلغ</TableHead>
                    <TableHead>طريقة الدفع</TableHead>
                    <TableHead>التاريخ</TableHead>
                    <TableHead>رقم المرجع</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {filteredPayments?.map((payment) => (
                    <TableRow key={payment.id}>
                      <TableCell className="font-medium">
                        {payment.payment_number}
                      </TableCell>
                      <TableCell>{payment.suppliers?.name}</TableCell>
                      <TableCell className="font-semibold text-success-text">
                        {formatMoney(payment.amount)}
                      </TableCell>
                      <TableCell>
                        <Badge variant="outline">
                          {paymentMethodLabels[payment.payment_method] ||
                            payment.payment_method}
                        </Badge>
                      </TableCell>
                      <TableCell>
                        {format(new Date(payment.payment_date), "dd MMM yyyy", {
                          locale: ar,
                        })}
                      </TableCell>
                      <TableCell>{payment.reference_number || "-"}</TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </div>
          )}
        </CardContent>
      </Card>

      <SupplierPaymentDialog open={dialogOpen} onOpenChange={setDialogOpen} />
    </div>
  );
}
