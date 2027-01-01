import { memo, type ReactNode } from "react";
import { Button } from "@/components/ui/button";
import {
  Plus,
  Upload,
  Merge,
  ScanSearch,
  Download,
  Loader2,
  MoreVertical,
  ChevronLeft,
} from "@/ui/icons";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { TapTooltip } from "@/components/ui/tap-tooltip";
import { CustomerSearchPreview } from "@/components/customers/filters/CustomerSearchPreview";
import { tooltips } from "@/lib/uiCopy";

interface CustomerPageHeaderProps {
  isMobile: boolean;
  canEdit: boolean;
  exportAllLoading: boolean;
  onAdd: () => void;
  onDuplicates: () => void;
  onMerge: () => void;
  onImport: () => void;
  onExportAll: () => void;
  totalCount?: number;
  filteredCount?: number;
  // Mobile search-first; desktop search lives in the filter toolbar.
  searchQuery?: string;
  onSearchChange?: (v: string) => void;
  // Optional slot rendered next to the title (mobile) — e.g. alerts bell
  mobileTitleSlot?: ReactNode;
  /** Optional "تخصيص العرض" entry rendered as a menu item (rendered as ReactNode). */
  layoutCustomizerSlot?: ReactNode;
}

export const CustomerPageHeader = memo(function CustomerPageHeader({
  isMobile,
  canEdit,
  exportAllLoading,
  onAdd,
  onDuplicates,
  onMerge,
  onImport,
  onExportAll,
  totalCount = 0,
  filteredCount,
  searchQuery,
  onSearchChange,
  mobileTitleSlot,
  layoutCustomizerSlot,
}: CustomerPageHeaderProps) {
  const countLabel =
    filteredCount != null && filteredCount !== totalCount
      ? `${filteredCount} من ${totalCount}`
      : `${totalCount}`;

  if (isMobile) {
    return (
      <div className="space-y-3">
        {/* Search-first: prominent search bar */}
        {onSearchChange && (
          <div data-customers-search>
            <CustomerSearchPreview
              value={searchQuery || ""}
              onChange={onSearchChange}
              className="w-full"
              mobileStyle
            />
          </div>
        )}
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2">
            <h1 className="text-base font-bold">العملاء</h1>
            <span className="text-xs text-muted-foreground bg-muted px-2 py-0.5 rounded-full tabular-nums">
              {countLabel}
            </span>
          </div>
          <div className="flex items-center gap-2">
            {mobileTitleSlot}
            <DropdownMenu>
              <TapTooltip
                content={tooltips.moreToolsDetailed}
                side="bottom"
                autoCloseMs={1600}
              >
                <DropdownMenuTrigger asChild>
                  <Button
                    variant="outline"
                    size="icon"
                    className="h-11 w-11"
                    aria-label={tooltips.moreTools}
                  >
                    <MoreVertical className="h-4.5 w-4.5" />
                  </Button>
                </DropdownMenuTrigger>
              </TapTooltip>
              <DropdownMenuContent align="end" className="w-64">
                {canEdit && (
                  <DropdownMenuItem
                    onClick={onAdd}
                    className="flex-col items-start gap-0.5 py-2"
                  >
                    <span className="flex items-center font-medium">
                      <Plus className="h-4 w-4 me-2" />
                      إضافة عميل
                    </span>
                    <span className="text-2xs text-muted-foreground ps-6">
                      إضافة سريعة لعميل جديد
                    </span>
                  </DropdownMenuItem>
                )}
                <DropdownMenuItem
                  onClick={onImport}
                  className="flex-col items-start gap-0.5 py-2"
                >
                  <span className="flex items-center font-medium">
                    <Upload className="h-4 w-4 me-2" />
                    استيراد
                  </span>
                  <span className="text-2xs text-muted-foreground ps-6">
                    رفع ملف Excel أو CSV لعملاء متعددين
                  </span>
                </DropdownMenuItem>
                <DropdownMenuItem
                  onClick={onExportAll}
                  disabled={exportAllLoading}
                  className="flex-col items-start gap-0.5 py-2"
                >
                  <span className="flex items-center font-medium">
                    <Download className="h-4 w-4 me-2" />
                    تصدير
                  </span>
                  <span className="text-2xs text-muted-foreground ps-6">
                    تنزيل قائمة العملاء كملف Excel
                  </span>
                </DropdownMenuItem>
                <DropdownMenuItem
                  onClick={onDuplicates}
                  className="flex-col items-start gap-0.5 py-2"
                >
                  <span className="flex items-center font-medium">
                    <ScanSearch className="h-4 w-4 me-2" />
                    كشف المكررين
                  </span>
                  <span className="text-2xs text-muted-foreground ps-6">
                    البحث عن بيانات مكررة بين العملاء
                  </span>
                </DropdownMenuItem>
                <DropdownMenuItem
                  onClick={onMerge}
                  className="flex-col items-start gap-0.5 py-2"
                >
                  <span className="flex items-center font-medium">
                    <Merge className="h-4 w-4 me-2" />
                    دمج
                  </span>
                  <span className="text-2xs text-muted-foreground ps-6">
                    دمج عميلين في سجل واحد
                  </span>
                </DropdownMenuItem>
              </DropdownMenuContent>
            </DropdownMenu>
            {layoutCustomizerSlot}
            {/* "إضافة" button removed on mobile — global FAB (AppLayout) handles new-customer entry. */}
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="flex flex-col sm:flex-row items-start sm:items-center justify-between gap-4">
      <div className="flex-1">
        {/* Breadcrumb */}
        <div className="flex items-center gap-1.5 text-xs text-muted-foreground mb-1">
          <span className="hover:text-foreground cursor-pointer transition-colors">
            الرئيسية
          </span>
          <ChevronLeft className="h-3 w-3" />
          <span className="text-foreground font-medium">العملاء</span>
        </div>
        <div className="flex items-center gap-3">
          <h1 className="text-xl md:text-2xl font-bold">إدارة العملاء</h1>
          <span className="text-sm text-muted-foreground bg-muted px-2.5 py-0.5 rounded-full tabular-nums">
            {countLabel}
          </span>
        </div>
      </div>
      <div className="flex items-center gap-2 w-full sm:w-auto">
        <DropdownMenu>
          <TapTooltip
            content={tooltips.toolsMenu}
            side="bottom"
            autoCloseMs={1600}
          >
            <DropdownMenuTrigger asChild>
              <Button variant="outline" size="sm">
                <MoreVertical className="h-4 w-4 me-2" />
                أدوات
              </Button>
            </DropdownMenuTrigger>
          </TapTooltip>
          <DropdownMenuContent align="end" className="w-64">
            <DropdownMenuItem
              onClick={onExportAll}
              disabled={exportAllLoading}
              className="flex-col items-start gap-0.5 py-2"
            >
              <span className="flex items-center font-medium">
                {exportAllLoading ? (
                  <Loader2 className="h-4 w-4 me-2 animate-spin" />
                ) : (
                  <Download className="h-4 w-4 me-2" />
                )}
                تصدير متقدم
              </span>
              <span className="text-2xs text-muted-foreground ps-6">
                تخصيص الأعمدة والفلاتر قبل التصدير
              </span>
            </DropdownMenuItem>
            <DropdownMenuItem
              onClick={onImport}
              className="flex-col items-start gap-0.5 py-2"
            >
              <span className="flex items-center font-medium">
                <Upload className="h-4 w-4 me-2" />
                استيراد
              </span>
              <span className="text-2xs text-muted-foreground ps-6">
                رفع ملف Excel أو CSV لعملاء متعددين
              </span>
            </DropdownMenuItem>
            <DropdownMenuItem
              onClick={onDuplicates}
              className="flex-col items-start gap-0.5 py-2"
            >
              <span className="flex items-center font-medium">
                <ScanSearch className="h-4 w-4 me-2" />
                كشف المكررين
              </span>
              <span className="text-2xs text-muted-foreground ps-6">
                البحث عن سجلات متشابهة بين العملاء
              </span>
            </DropdownMenuItem>
            <DropdownMenuItem
              onClick={onMerge}
              className="flex-col items-start gap-0.5 py-2"
            >
              <span className="flex items-center font-medium">
                <Merge className="h-4 w-4 me-2" />
                دمج
              </span>
              <span className="text-2xs text-muted-foreground ps-6">
                دمج عميلين في سجل واحد مع نقل البيانات
              </span>
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
        {layoutCustomizerSlot}
        {canEdit && (
          <TapTooltip
            content={tooltips.quickAddCustomer}
            side="bottom"
            autoCloseMs={1500}
          >
            <Button onClick={onAdd} className="flex-1 sm:flex-none">
              <Plus className="h-4 w-4 me-2" />
              إضافة عميل
            </Button>
          </TapTooltip>
        )}
      </div>
    </div>
  );
});
