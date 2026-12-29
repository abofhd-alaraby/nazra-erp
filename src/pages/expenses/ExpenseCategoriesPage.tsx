import { useState, useCallback } from "react";
import PageHeader from "@/components/navigation/PageHeader";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { useToast } from "@/hooks/use-toast";
import { useIsMobile } from "@/hooks/use-mobile";
import { PullToRefresh } from "@/components/mobile/PullToRefresh";
import { MobileListSkeleton } from "@/components/mobile/MobileListSkeleton";
import { DataCard } from "@/components/mobile/DataCard";
import { EmptyState } from "@/components/shared/EmptyState";
import { ListErrorState } from "@/components/shared/ListErrorState";
import { VirtualizedMobileList } from "@/components/table/VirtualizedMobileList";
import { useListState } from "@/hooks/useListState";
import { Plus, FolderTree, Pencil, Trash2 } from "@/ui/icons";
import { ExpenseCategoryFormDialog } from "@/components/expenses/ExpenseCategoryFormDialog";
import {
  useAllExpenseCategories,
  useDeleteExpenseCategory,
} from "@/hooks/expenses";
import { mapRepoError } from "@/lib/repositories/_base";
import { getSafeErrorMessage } from "@/lib/errorHandler";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";

interface ExpenseCategory {
  id: string;
  name: string;
  description: string | null;
  is_active: boolean;
  parent_id: string | null;
  created_at: string;
}

const VIRTUALIZATION_THRESHOLD = 50;

export default function ExpenseCategoriesPage() {
  const [isDialogOpen, setIsDialogOpen] = useState(false);
  const [selectedCategory, setSelectedCategory] =
    useState<ExpenseCategory | null>(null);
  const [deleteId, setDeleteId] = useState<string | null>(null);
  const { toast } = useToast();
  const isMobile = useIsMobile();

  const {
    data: categories,
    isLoading,
    error,
    refetch,
  } = useAllExpenseCategories() as {
    data?: ExpenseCategory[];
    isLoading: boolean;
    error: unknown;
    refetch: () => Promise<unknown>;
  };

  const listState = useListState({ data: categories, isLoading, error });

  const deleteMutation = useDeleteExpenseCategory();

  const handleEdit = useCallback((category: ExpenseCategory) => {
    setSelectedCategory(category);
    setIsDialogOpen(true);
  }, []);

  const handleDialogClose = useCallback(() => {
    setIsDialogOpen(false);
    setSelectedCategory(null);
  }, []);

  const handleRefresh = useCallback(async () => {
    await refetch();
  }, [refetch]);

  const handleConfirmDelete = useCallback(() => {
    if (!deleteId) return;
    deleteMutation.mutate(deleteId, {
      onSuccess: () => {
        toast({ title: "تم حذف التصنيف" });
        setDeleteId(null);
      },
      onError: (error) => {
        const description = mapRepoError(
          error,
          getSafeErrorMessage(error),
        ).message;
        toast({ title: "حدث خطأ", description, variant: "destructive" });
      },
    });
  }, [deleteId, deleteMutation, toast]);

  const shouldVirtualize = (categories?.length ?? 0) > VIRTUALIZATION_THRESHOLD;

  const renderMobileCategoryItem = useCallback(
    (category: ExpenseCategory) => (
      <DataCard
        title={category.name}
        subtitle={category.description || "بدون وصف"}
        badge={{
          text: category.is_active ? "نشط" : "غير نشط",
          variant: category.is_active ? "default" : "secondary",
        }}
        onClick={() => handleEdit(category)}
      />
    ),
    [handleEdit],
  );

  const content = (
    <div className="space-y-6">
      <PageHeader
        title="تصنيفات المصروفات"
        description="إدارة تصنيفات المصروفات"
        actions={
          <Button onClick={() => setIsDialogOpen(true)}>
            <Plus className="h-4 w-4 ms-2" />
            تصنيف جديد
          </Button>
        }
      />

      {listState === "loading" ? (
        <MobileListSkeleton count={5} />
      ) : listState === "error" ? (
        <ListErrorState error={error} onRetry={() => refetch()} />
      ) : listState === "empty" ? (
        <EmptyState
          icon={FolderTree}
          title="لا توجد تصنيفات"
          description="ابدأ بإضافة تصنيف جديد للمصروفات"
          action={{
            label: "إضافة تصنيف",
            onClick: () => setIsDialogOpen(true),
            icon: Plus,
          }}
        />
      ) : isMobile ? (
        shouldVirtualize && categories ? (
          <VirtualizedMobileList
            data={categories}
            renderItem={renderMobileCategoryItem}
            getItemKey={(cat) => cat.id}
            itemHeight={100}
          />
        ) : (
          <div className="space-y-3">
            {categories?.map((category) => (
              <div key={category.id}>{renderMobileCategoryItem(category)}</div>
            ))}
          </div>
        )
      ) : (
        <Card>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>الاسم</TableHead>
                <TableHead>الوصف</TableHead>
                <TableHead>الحالة</TableHead>
                <TableHead>إجراءات</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {categories?.map((category) => (
                <TableRow key={category.id}>
                  <TableCell className="font-medium">{category.name}</TableCell>
                  <TableCell>{category.description || "-"}</TableCell>
                  <TableCell>
                    <Badge
                      variant={category.is_active ? "default" : "secondary"}
                    >
                      {category.is_active ? "نشط" : "غير نشط"}
                    </Badge>
                  </TableCell>
                  <TableCell>
                    <div className="flex gap-1">
                      <Button
                        size="icon"
                        variant="ghost"
                        onClick={() => handleEdit(category)}
                      >
                        <Pencil className="h-4 w-4" />
                      </Button>
                      <Button
                        size="icon"
                        variant="ghost"
                        className="text-destructive"
                        onClick={() => setDeleteId(category.id)}
                      >
                        <Trash2 className="h-4 w-4" />
                      </Button>
                    </div>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </Card>
      )}

      <ExpenseCategoryFormDialog
        open={isDialogOpen}
        onOpenChange={handleDialogClose}
        category={selectedCategory}
      />

      <AlertDialog open={!!deleteId} onOpenChange={() => setDeleteId(null)}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>تأكيد الحذف</AlertDialogTitle>
            <AlertDialogDescription>
              هل أنت متأكد من حذف هذا التصنيف؟ لا يمكن التراجع عن هذا الإجراء.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>إلغاء</AlertDialogCancel>
            <AlertDialogAction
              className="bg-destructive hover:bg-destructive/90"
              onClick={handleConfirmDelete}
            >
              حذف
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );

  if (isMobile) {
    return (
      <PullToRefresh onRefresh={handleRefresh}>
        <div className="p-4">{content}</div>
      </PullToRefresh>
    );
  }

  return <div className="p-6">{content}</div>;
}
