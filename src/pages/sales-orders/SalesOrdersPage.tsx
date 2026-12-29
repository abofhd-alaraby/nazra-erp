import { useState, useEffect } from "react";
import { useNavigate, useSearchParams } from "@/lib/router-compat";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import {
  Table,
  TableBody,
  TableCell,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  Plus,
  Search,
  ShoppingCart,
  Printer,
  Eye,
  Calendar,
  RefreshCw,
} from "@/ui/icons";
import { useToast } from "@/hooks/use-toast";
import { EntityLink } from "@/components/shared/EntityLink";
import SalesOrderFormDialog from "@/components/sales-orders/SalesOrderFormDialog";
import { SalesOrderPrintView } from "@/components/print/SalesOrderPrintView";
import { ExportWithTemplateButton } from "@/components/export/ExportWithTemplateButton";
import { DataTableHeader } from "@/components/ui/data-table-header";
import { DataTableActions } from "@/components/ui/data-table-actions";
import { useTableSort } from "@/hooks/useTableSort";
import { useTableFilter } from "@/hooks/useTableFilter";
import { useAuth } from "@/hooks/useAuth";
import { usePermissions } from "@/hooks/usePermissions";
import { useIsMobile } from "@/hooks/use-mobile";
import { DataCard } from "@/components/mobile/DataCard";
import { PullToRefresh } from "@/components/mobile/PullToRefresh";
import { EmptyState } from "@/components/shared/EmptyState";
import { ListErrorState } from "@/components/shared/ListErrorState";
import {
  MobileListSkeleton,
  MobileStatSkeleton,
} from "@/components/mobile/MobileListSkeleton";
import { TableSkeleton } from "@/components/ui/table-skeleton";
import { verifyPermissionOnServer } from "@/lib/api/secureOperations";
import {
  useSalesOrdersList,
  useDeleteSalesOrder,
} from "@/hooks/useSalesOrders";
import type { SalesOrderRow } from "@/application/queries/sales-orders";
import { formatDate, formatNumber, formatMoney } from "@/lib/format";

type SalesOrder = SalesOrderRow;

const statusLabels: Record<string, string> = {
  draft: "مسودة",
  pending: "قيد الانتظار",
  approved: "معتمد",
  cancelled: "ملغي",
  completed: "مكتمل",
};

const statusColors: Record<string, string> = {
  draft: "bg-muted text-muted-foreground",
  pending: "bg-warning/10 text-warning",
  approved: "bg-success/10 text-success",
  cancelled: "bg-destructive/10 text-destructive",
  completed: "bg-info/10 text-info",
};

const SalesOrdersPage = () => {
  const [searchParams, setSearchParams] = useSearchParams();
  const [searchQuery, setSearchQuery] = useState("");
  const [dialogOpen, setDialogOpen] = useState(false);
  const [selectedOrder, setSelectedOrder] = useState<SalesOrder | null>(null);
  const [printDialogOpen, setPrintDialogOpen] = useState(false);
  const [printOrderId, setPrintOrderId] = useState<string | null>(null);
  const { toast } = useToast();
  const { userRole } = useAuth();
  const { hasPermission } = usePermissions();
  const navigate = useNavigate();
  const isMobile = useIsMobile();

  const canCreate = hasPermission("sales_orders", "create");
  const canEdit = hasPermission("sales_orders", "edit");
  const canDelete = hasPermission("sales_orders", "delete");

  // Handle action parameter from URL (FAB/QuickActions)
  useEffect(() => {
    const action = searchParams.get("action");
    if (action === "new" || action === "create") {
      // A deep link must not open a form the person cannot submit.
      if (!hasPermission("sales_orders", "create")) return;
      setDialogOpen(true);
      setSearchParams({}, { replace: true });
    }
    // hasPermission is false while the permissions load; without it the link is
    // dropped on the first render and the effect never runs again.
  }, [searchParams, setSearchParams, hasPermission]);

  const {
    data: orders = [],
    isLoading,
    error,
    refetch,
  } = useSalesOrdersList({}, 1000);

  const deleteSO = useDeleteSalesOrder();
  const handleDelete = async (id: string) => {
    const hasPermission = await verifyPermissionOnServer(
      "sales_orders",
      "delete",
    );
    if (!hasPermission) {
      toast({
        title: "غير مصرح",
        description: "ليس لديك صلاحية حذف أوامر البيع",
        variant: "destructive",
      });
      return;
    }
    deleteSO.mutate(id);
  };
  const deleteMutation = { mutate: handleDelete };

  // Filter by search
  const searchFiltered = orders.filter(
    (order) =>
      order.order_number.toLowerCase().includes(searchQuery.toLowerCase()) ||
      order.customers?.name?.toLowerCase().includes(searchQuery.toLowerCase()),
  );

  const { filteredData, filters, setFilter } = useTableFilter(searchFiltered);
  const { sortedData, sortConfig, requestSort } = useTableSort(filteredData);

  const stats = {
    total: orders.length,
    pending: orders.filter((o) => o.status === "pending").length,
    completed: orders.filter((o) => o.status === "completed").length,
    totalValue: orders.reduce((sum, o) => sum + Number(o.total_amount), 0),
  };

  const handleEdit = (order: SalesOrder) => {
    setSelectedOrder(order);
    setDialogOpen(true);
  };

  const handleNew = () => {
    setSelectedOrder(null);
    setDialogOpen(true);
  };

  const handleRefresh = async () => {
    await refetch();
  };

  const statItems = [
    {
      label: "إجمالي الأوامر",
      value: stats.total,
      icon: ShoppingCart,
      color: "text-primary-text",
      bgColor: "bg-primary/10",
    },
    {
      label: "قيد الانتظار",
      value: stats.pending,
      icon: RefreshCw,
      color: "text-warning",
      bgColor: "bg-warning/10",
    },
    {
      label: "مكتملة",
      value: stats.completed,
      icon: ShoppingCart,
      color: "text-success",
      bgColor: "bg-success/10",
    },
    {
      label: "إجمالي القيمة",
      value: `${formatMoney(stats.totalValue)}`,
      icon: ShoppingCart,
      color: "text-info",
      bgColor: "bg-info/10",
    },
  ];

  // Mobile View
  const renderMobileView = () => {
    if (isLoading) {
      return (
        <div className="space-y-5">
          <div className="h-11 rounded-md bg-muted animate-pulse" />
          <MobileStatSkeleton count={4} />
          <MobileListSkeleton count={5} variant="order" />
        </div>
      );
    }

    if (error) {
      return <ListErrorState error={error} onRetry={() => refetch()} />;
    }

    return (
      <PullToRefresh onRefresh={handleRefresh}>
        <div className="space-y-5">
          {/* 1. Search — primary */}
          <div className="relative">
            <Search className="absolute start-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground pointer-events-none" />
            <Input
              placeholder="بحث برقم الأمر أو اسم العميل..."
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              className="pe-10 h-11"
              inputMode="search"
            />
          </div>

          {/* 2. Stats chips — secondary, compact */}
          <div className="flex gap-2.5 overflow-x-auto pb-1 scrollbar-hide -mx-4 px-4">
            {statItems.map((stat, i) => (
              <Card
                key={i}
                className="min-w-[130px] shrink-0 border-border/60 shadow-xs"
              >
                <CardContent className="p-2.5">
                  <div className="flex items-center gap-2">
                    <div className={`p-1.5 rounded-md ${stat.bgColor}`}>
                      <stat.icon className={`h-3.5 w-3.5 ${stat.color}`} />
                    </div>
                    <div className="min-w-0">
                      <p className="text-base font-bold tabular-nums leading-tight">
                        {stat.value}
                      </p>
                      <p className="text-[11px] text-muted-foreground leading-tight truncate">
                        {stat.label}
                      </p>
                    </div>
                  </div>
                </CardContent>
              </Card>
            ))}
          </div>

          {/* Orders List */}
          {sortedData.length === 0 ? (
            <EmptyState
              icon={ShoppingCart}
              title="لا توجد أوامر بيع"
              description="ابدأ بإضافة أمر بيع جديد"
              action={
                canCreate
                  ? {
                      label: "أمر بيع جديد",
                      onClick: handleNew,
                      icon: Plus,
                    }
                  : undefined
              }
            />
          ) : (
            <div className="space-y-3">
              {sortedData.map((order) => (
                <DataCard
                  key={order.id}
                  title={order.order_number}
                  subtitle={order.customers?.name || "بدون عميل"}
                  badge={{
                    text: statusLabels[order.status],
                    variant:
                      order.status === "completed"
                        ? "default"
                        : order.status === "pending"
                          ? "secondary"
                          : "outline",
                  }}
                  icon={<ShoppingCart className="h-5 w-5" />}
                  fields={[
                    {
                      label: "الإجمالي",
                      value: `${formatMoney(Number(order.total_amount))}`,
                    },
                    {
                      label: "التاريخ",
                      value: formatDate(new Date(order.created_at)),
                      icon: <Calendar className="h-4 w-4" />,
                    },
                  ]}
                  onClick={() => navigate(`/sales-orders/${order.id}`)}
                  onView={() => navigate(`/sales-orders/${order.id}`)}
                  onEdit={canEdit ? () => handleEdit(order) : undefined}
                  onDelete={
                    canDelete
                      ? () => deleteMutation.mutate(order.id)
                      : undefined
                  }
                />
              ))}
            </div>
          )}
        </div>
      </PullToRefresh>
    );
  };

  // Desktop View
  const renderTableView = () => {
    if (isLoading) {
      return <TableSkeleton rows={5} columns={7} />;
    }

    if (error) {
      return <ListErrorState error={error} onRetry={() => refetch()} />;
    }

    if (sortedData.length === 0) {
      return (
        <EmptyState
          icon={ShoppingCart}
          title="لا توجد أوامر بيع"
          description="ابدأ بإضافة أمر بيع جديد"
          action={
            canCreate
              ? {
                  label: "أمر بيع جديد",
                  onClick: handleNew,
                  icon: Plus,
                }
              : undefined
          }
        />
      );
    }

    return (
      <div className="w-full">
        <Table>
          <TableHeader>
            <TableRow>
              <DataTableHeader
                label="رقم الأمر"
                sortKey="order_number"
                sortConfig={sortConfig}
                onSort={requestSort}
              />
              <DataTableHeader label="العميل" />
              <DataTableHeader
                label="الإجمالي"
                sortKey="total_amount"
                sortConfig={sortConfig}
                onSort={requestSort}
              />
              <DataTableHeader
                label="الحالة"
                filterKey="status"
                filterType="select"
                filterOptions={[
                  { value: "draft", label: "مسودة" },
                  { value: "pending", label: "قيد الانتظار" },
                  { value: "approved", label: "معتمد" },
                  { value: "completed", label: "مكتمل" },
                  { value: "cancelled", label: "ملغي" },
                ]}
                filterValue={filters.status as string}
                onFilter={setFilter}
              />
              <DataTableHeader label="تاريخ التسليم" />
              <DataTableHeader
                label="تاريخ الإنشاء"
                sortKey="created_at"
                sortConfig={sortConfig}
                onSort={requestSort}
              />
              <DataTableHeader label="إجراءات" className="text-end" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {sortedData.map((order) => (
              <TableRow
                key={order.id}
                className="cursor-pointer hover:bg-muted/50"
                onClick={() => navigate(`/sales-orders/${order.id}`)}
              >
                <TableCell>
                  <EntityLink type="sales-order" id={order.id}>
                    {order.order_number}
                  </EntityLink>
                </TableCell>
                <TableCell>
                  {order.customers?.name ? (
                    <EntityLink type="customer" id={order.customer_id}>
                      {order.customers.name}
                    </EntityLink>
                  ) : (
                    "-"
                  )}
                </TableCell>
                <TableCell>
                  <span className="font-bold">
                    {formatNumber(Number(order.total_amount))}
                  </span>
                </TableCell>
                <TableCell>
                  <Badge className={statusColors[order.status]}>
                    {statusLabels[order.status]}
                  </Badge>
                </TableCell>
                <TableCell>
                  {order.delivery_date
                    ? formatDate(new Date(order.delivery_date))
                    : "-"}
                </TableCell>
                <TableCell>{formatDate(new Date(order.created_at))}</TableCell>
                <TableCell>
                  <div
                    className="flex gap-1"
                    onClick={(e) => e.stopPropagation()}
                  >
                    <Button
                      variant="ghost"
                      size="icon"
                      onClick={() => navigate(`/sales-orders/${order.id}`)}
                    >
                      <Eye className="h-4 w-4" />
                    </Button>
                    <Button
                      variant="ghost"
                      size="icon"
                      onClick={() => {
                        setPrintOrderId(order.id);
                        setPrintDialogOpen(true);
                      }}
                    >
                      <Printer className="h-4 w-4" />
                    </Button>
                    <DataTableActions
                      onEdit={() => handleEdit(order)}
                      onDelete={() => deleteMutation.mutate(order.id)}
                      canEdit={canEdit}
                      canDelete={canDelete}
                      deleteDescription="سيتم حذف أمر البيع وجميع بنوده نهائياً."
                    />
                  </div>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>
    );
  };

  return (
    <div className="space-y-6 animate-fade-in">
      {/* Header */}
      <div className="flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold">أوامر البيع</h1>
          <p className="text-muted-foreground">إدارة أوامر البيع للعملاء</p>
        </div>
        <div className="flex gap-2">
          {!isMobile && (
            <ExportWithTemplateButton
              section="sales_orders"
              sectionLabel="أوامر البيع"
              data={sortedData}
              columns={[
                { key: "order_number", label: "رقم الأمر" },
                { key: "customers.name", label: "العميل" },
                { key: "total_amount", label: "الإجمالي" },
                { key: "status", label: "الحالة" },
                { key: "delivery_date", label: "تاريخ التسليم" },
                { key: "created_at", label: "تاريخ الإنشاء" },
              ]}
            />
          )}
          {canCreate && (
            <Button onClick={handleNew} size={isMobile ? "sm" : "default"}>
              <Plus className="h-4 w-4 ms-2" />
              {isMobile ? "جديد" : "أمر بيع جديد"}
            </Button>
          )}
        </div>
      </div>

      {/* Content */}
      {isMobile ? (
        renderMobileView()
      ) : (
        <>
          {/* Desktop Stats */}
          <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
            {statItems.map((stat, i) => (
              <Card key={i}>
                <CardContent className="p-4">
                  <div className="flex items-center gap-3">
                    <div className={`p-2 rounded-lg ${stat.bgColor}`}>
                      <stat.icon className={`h-5 w-5 ${stat.color}`} />
                    </div>
                    <div>
                      <p className="text-2xl font-bold">{stat.value}</p>
                      <p className="text-sm text-muted-foreground">
                        {stat.label}
                      </p>
                    </div>
                  </div>
                </CardContent>
              </Card>
            ))}
          </div>

          {/* Search */}
          <Card>
            <CardContent className="p-4">
              <div className="relative flex-1">
                <Search className="absolute start-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground" />
                <Input
                  placeholder="بحث برقم الأمر أو اسم العميل..."
                  value={searchQuery}
                  onChange={(e) => setSearchQuery(e.target.value)}
                  className="pe-10"
                />
              </div>
            </CardContent>
          </Card>

          {/* Table */}
          <Card>
            <CardHeader>
              <CardTitle>قائمة أوامر البيع</CardTitle>
            </CardHeader>
            <CardContent>{renderTableView()}</CardContent>
          </Card>
        </>
      )}

      <SalesOrderFormDialog
        open={dialogOpen}
        onOpenChange={setDialogOpen}
        order={selectedOrder}
      />

      {printOrderId && (
        <SalesOrderPrintView
          orderId={printOrderId}
          open={printDialogOpen}
          onOpenChange={setPrintDialogOpen}
        />
      )}
    </div>
  );
};

export default SalesOrdersPage;
