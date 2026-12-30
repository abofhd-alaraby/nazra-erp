import { useState } from "react";
import { useAuth } from "@/hooks/useAuth";
import { Card, CardContent } from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Textarea } from "@/components/ui/textarea";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from "@/components/ui/dialog";
import { Skeleton } from "@/components/ui/skeleton";
import { toast } from "sonner";
import {
  ClipboardCheck,
  CheckCircle2,
  XCircle,
  Clock,
  AlertCircle,
} from "@/ui/icons";
import {
  usePendingApprovals,
  useExecuteApprovalAction,
} from "@/hooks/approvals";
import type {
  ApprovalRecord,
  ApprovalStatusFilter,
} from "@/lib/repositories/approvalRepository";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { EmptyState } from "@/components/shared/EmptyState";
import { useListState } from "@/hooks/useListState";
import { PeriodReopenRequests } from "@/components/accounting/PeriodReopenRequests";
import { formatDate } from "@/lib/format";

const statusLabels: Record<string, string> = {
  pending: "معلقة",
  approved: "موافق عليها",
  rejected: "مرفوضة",
  escalated: "مصعّدة",
};

const statusColors: Record<string, string> = {
  pending: "bg-warning/10 text-warning",
  approved: "bg-success/10 text-success",
  rejected: "bg-destructive/10 text-destructive",
  escalated: "bg-info/10 text-info",
};

const entityLabels: Record<string, string> = {
  invoice: "فاتورة",
  expense: "مصروف",
  purchase_order: "أمر شراء",
  journal: "قيد يومي",
  reopen_period: "فتح فترة مقفلة",
};

const ApprovalsPage = () => {
  const { user, userRole } = useAuth();
  const [activeTab, setActiveTab] = useState<ApprovalStatusFilter>("pending");
  const [rejectDialogOpen, setRejectDialogOpen] = useState(false);
  const [rejectingId, setRejectingId] = useState<string | null>(null);
  const [rejectionReason, setRejectionReason] = useState("");

  const {
    data: records = [],
    isLoading,
    error,
    refetch,
  } = usePendingApprovals({
    status: activeTab,
  });
  // Tab acts as a filter — distinguish "no records in this tab" from "no records at all".
  const listState = useListState({
    data: records,
    isLoading,
    error,
    hasFilters: activeTab !== "all",
  });

  const executeMutation = useExecuteApprovalAction();

  const handleApprove = (recordId: string) => {
    executeMutation.mutate(
      {
        recordId,
        action: "approve",
        userId: user?.id,
        requestSource: records.find((r) => r.id === recordId)?.request_source,
      },
      {
        onSuccess: () => toast.success("تمت الموافقة بنجاح"),
        onError: (err: unknown) =>
          toast.error((err as Error)?.message || "حدث خطأ أثناء الموافقة"),
      },
    );
  };

  const handleReject = (recordId: string, reason: string) => {
    executeMutation.mutate(
      {
        recordId,
        action: "reject",
        rejectionReason: reason,
        requestSource: records.find((r) => r.id === recordId)?.request_source,
      },
      {
        onSuccess: () => {
          toast.success("تم رفض الطلب");
          setRejectDialogOpen(false);
          setRejectingId(null);
          setRejectionReason("");
        },
        onError: (err: unknown) =>
          toast.error((err as Error)?.message || "حدث خطأ أثناء الرفض"),
      },
    );
  };

  const pendingCount = records.filter((r) => r.status === "pending").length;

  const renderRecordCard = (record: ApprovalRecord) => (
    <Card key={record.id}>
      <CardContent className="p-4">
        <div className="flex items-start justify-between gap-4">
          <div className="flex items-start gap-3 flex-1">
            <div className="p-2 rounded-lg bg-primary/10 mt-0.5">
              <ClipboardCheck className="h-5 w-5 text-primary" />
            </div>
            <div className="flex-1 min-w-0">
              <div className="flex items-center gap-2 flex-wrap">
                <h3 className="font-semibold">
                  {entityLabels[record.entity_type] || record.entity_type}
                </h3>
                <Badge className={statusColors[record.status]}>
                  {statusLabels[record.status]}
                </Badge>
              </div>
              <p className="text-sm text-muted-foreground mt-1">
                الكيان: {record.entity_id.substring(0, 8)}...
              </p>
              <div className="flex items-center gap-4 mt-2 text-xs text-muted-foreground">
                <span className="flex items-center gap-1">
                  <Clock className="h-3 w-3" />
                  {formatDate(new Date(record.created_at), {
                    year: "numeric",
                    month: "short",
                    day: "numeric",
                    hour: "2-digit",
                    minute: "2-digit",
                  })}
                </span>
                {record.approved_by && record.approved_by.length > 0 && (
                  <span>{record.approved_by.length} موافقة</span>
                )}
              </div>
              {record.rejection_reason && (
                <div className="mt-2 p-2 rounded bg-destructive/5 text-sm">
                  <span className="font-medium text-destructive">
                    سبب الرفض:{" "}
                  </span>
                  {record.rejection_reason}
                </div>
              )}
              {record.request_reason && (
                <p className="text-sm mt-2">
                  سبب الطلب: {record.request_reason}
                </p>
              )}
            </div>
          </div>
          {record.status === "pending" &&
            (record.request_source !== "financial" || userRole === "admin") && (
              <div className="flex gap-2 shrink-0">
                <Button
                  size="sm"
                  className="gap-1"
                  onClick={() => handleApprove(record.id)}
                  disabled={executeMutation.isPending}
                >
                  <CheckCircle2 className="h-4 w-4" />
                  موافقة
                </Button>
                <Button
                  size="sm"
                  variant="destructive"
                  className="gap-1"
                  onClick={() => {
                    setRejectingId(record.id);
                    setRejectDialogOpen(true);
                  }}
                >
                  <XCircle className="h-4 w-4" />
                  رفض
                </Button>
              </div>
            )}
        </div>
      </CardContent>
    </Card>
  );

  return (
    <div className="space-y-6 animate-fade-in">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-2xl font-bold">طلبات الموافقة</h1>
          <p className="text-muted-foreground">
            مراجعة والبت في الطلبات المعلقة
          </p>
        </div>
        {pendingCount > 0 && (
          <Badge variant="destructive" className="text-lg px-3 py-1">
            {pendingCount} معلقة
          </Badge>
        )}
      </div>

      <PeriodReopenRequests />
      <Tabs
        value={activeTab}
        onValueChange={(v) => setActiveTab(v as ApprovalStatusFilter)}
      >
        <TabsList className="grid w-full grid-cols-4">
          <TabsTrigger value="pending" className="gap-1">
            <Clock className="h-4 w-4" />
            معلقة
          </TabsTrigger>
          <TabsTrigger value="approved" className="gap-1">
            <CheckCircle2 className="h-4 w-4" />
            موافق عليها
          </TabsTrigger>
          <TabsTrigger value="rejected" className="gap-1">
            <XCircle className="h-4 w-4" />
            مرفوضة
          </TabsTrigger>
          <TabsTrigger value="all">الكل</TabsTrigger>
        </TabsList>

        <TabsContent value={activeTab} className="mt-4">
          {listState === "loading" ? (
            <div className="space-y-3">
              {[1, 2, 3].map((i) => (
                <Skeleton key={i} className="h-24 w-full" />
              ))}
            </div>
          ) : listState === "error" ? (
            <ListErrorState error={error} onRetry={() => refetch()} />
          ) : listState === "empty-filtered" ? (
            <EmptyState
              icon={AlertCircle}
              title={`لا توجد طلبات ${statusLabels[activeTab] || ""}`}
              description="جرّب تبويبًا آخر لعرض الطلبات في حالات مختلفة."
              action={{
                label: "عرض الكل",
                onClick: () => setActiveTab("all"),
                variant: "outline",
              }}
              compact
            />
          ) : listState === "empty" ? (
            <EmptyState
              icon={AlertCircle}
              title="لا توجد طلبات موافقة"
              description="ستظهر هنا الطلبات التي تحتاج إلى مراجعتك."
              compact
            />
          ) : (
            <div className="space-y-3">{records.map(renderRecordCard)}</div>
          )}
        </TabsContent>
      </Tabs>

      {/* Rejection Dialog */}
      <Dialog
        open={rejectDialogOpen}
        onOpenChange={(open) => !open && setRejectDialogOpen(false)}
      >
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>سبب الرفض</DialogTitle>
          </DialogHeader>
          <Textarea
            value={rejectionReason}
            onChange={(e) => setRejectionReason(e.target.value)}
            placeholder="اذكر سبب رفض هذا الطلب..."
            rows={4}
          />
          <DialogFooter>
            <Button
              variant="outline"
              onClick={() => setRejectDialogOpen(false)}
            >
              إلغاء
            </Button>
            <Button
              variant="destructive"
              onClick={() => {
                if (rejectingId && rejectionReason.trim()) {
                  handleReject(rejectingId, rejectionReason.trim());
                }
              }}
              disabled={!rejectionReason.trim() || executeMutation.isPending}
            >
              {executeMutation.isPending ? "جاري الرفض..." : "تأكيد الرفض"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
};

export default ApprovalsPage;
