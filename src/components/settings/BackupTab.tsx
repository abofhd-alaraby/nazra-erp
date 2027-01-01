import { useState, useRef, useCallback } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CardDescription,
} from "@/components/ui/card";
import { Button } from "@/components/ui/button";
import { Checkbox } from "@/components/ui/checkbox";
import { ScrollArea } from "@/components/ui/scroll-area";
import { Skeleton } from "@/components/ui/skeleton";
import { Alert, AlertDescription } from "@/components/ui/alert";
import {
  Database,
  Download,
  FileSpreadsheet,
  FileJson,
  Loader2,
  Table as TableIcon,
  Upload,
  CheckCircle,
  XCircle,
  AlertTriangle,
} from "@/ui/icons";
import { toast } from "sonner";
// xlsx loaded dynamically inside handlers (perf: tree-shaken from main bundle)
import { format } from "date-fns";
import { logErrorSafely, getSafeErrorMessage } from "@/lib/errorHandler";
import { ImportOptionsDialog, type ImportMode } from "./ImportOptionsDialog";
import { formatNumber } from "@/lib/format";
import { readWholeTable } from "@/lib/backup/readWholeTable";
import {
  buildBackupWorkbook,
  overallFileSuffix,
  overallLabel,
  overallStatus,
  readTableSheetRows,
  reasonText,
  statusLabel,
  type ExportTableReport,
  type XlsxLike,
} from "@/lib/backup/exportWorkbook";

// Table definitions with match keys for smart import
const tables = [
  { name: "customers", label: "العملاء", matchKeys: ["name", "phone"] },
  { name: "suppliers", label: "الموردين", matchKeys: ["name", "phone"] },
  { name: "products", label: "المنتجات", matchKeys: ["sku", "name"] },
  { name: "invoices", label: "الفواتير", matchKeys: ["invoice_number"] },
  {
    name: "quotations",
    label: "عروض الأسعار",
    matchKeys: ["quotation_number"],
  },
  { name: "sales_orders", label: "أوامر البيع", matchKeys: ["order_number"] },
  {
    name: "purchase_orders",
    label: "أوامر الشراء",
    matchKeys: ["order_number"],
  },
  { name: "payments", label: "المدفوعات", matchKeys: ["payment_number"] },
  { name: "employees", label: "الموظفين", matchKeys: ["employee_number"] },
  { name: "tasks", label: "المهام", matchKeys: ["title"] },
];

interface ImportResult {
  table: string;
  tableLabel: string;
  inserted: number;
  updated: number;
  skipped: number;
  errors: number;
}

/**
 * A user-facing reason for a failed table. The raw database message stays in the
 * exported file and the logs; the screen never shows schema or policy details.
 */
function describeExportError(error: string | null): string {
  if (!error) return "سبب غير معروف";
  if (/permission denied/i.test(error)) return "لا توجد صلاحية لقراءة الجدول";
  if (/does not exist/i.test(error))
    return "الجدول غير موجود في قاعدة البيانات";
  if (/timeout|timed out/i.test(error)) return "انتهت مهلة القراءة";
  return "فشلت قراءة الجدول";
}

/** Identifies one export, so a sheet found on its own can be traced back to it. */
function newExportId(): string {
  const cryptoApi = globalThis.crypto;
  if (cryptoApi && typeof cryptoApi.randomUUID === "function") {
    return cryptoApi.randomUUID();
  }
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
}

export function BackupTab() {
  const queryClient = useQueryClient();
  const [selectedTables, setSelectedTables] = useState<string[]>([]);
  const [exportFormat, setExportFormat] = useState<"excel" | "json">("excel");
  const [isExporting, setIsExporting] = useState(false);
  const [isImporting, setIsImporting] = useState(false);
  const [showImportDialog, setShowImportDialog] = useState(false);
  const [importData, setImportData] = useState<Record<string, any[]> | null>(
    null,
  );
  const [importResults, setImportResults] = useState<ImportResult[] | null>(
    null,
  );
  const [exportReport, setExportReport] = useState<ExportTableReport[] | null>(
    null,
  );
  const fileInputRef = useRef<HTMLInputElement>(null);

  const { data: tableCounts = {}, isLoading } = useQuery({
    queryKey: ["backup-table-counts"],
    queryFn: async () => {
      const counts: Record<string, number> = {};
      for (const table of tables) {
        const { count, error } = await supabase
          .from(table.name as never)
          .select("*", { count: "exact", head: true });
        // -1 = the count could not be read, so a refused read never shows as 0 rows.
        counts[table.name] = error ? -1 : (count ?? 0);
      }
      return counts;
    },
  });

  const toggleTable = (name: string) => {
    setSelectedTables((prev) =>
      prev.includes(name) ? prev.filter((t) => t !== name) : [...prev, name],
    );
  };

  const handleExport = async () => {
    if (selectedTables.length === 0) {
      toast.error("يرجى اختيار جدول واحد على الأقل");
      return;
    }
    setIsExporting(true);
    setExportReport(null);
    try {
      const allData: Record<string, any[]> = {};
      const report: ExportTableReport[] = [];

      for (const tableName of selectedTables) {
        const label =
          tables.find((t) => t.name === tableName)?.label || tableName;
        const read = await readWholeTable(tableName);
        report.push({
          table: tableName,
          label,
          rows: read.rows.length,
          total: read.total,
          status: read.status,
          reason: read.reason,
          error: read.error,
        });
        // A table that failed on its first page is left out of the data body
        // entirely, so nobody can read it back as a real empty table. What was
        // read before a later failure is kept and marked partial in the manifest.
        if (read.rows.length > 0) allData[tableName] = read.rows;
      }

      const overall = overallStatus(report);
      const failed = report.filter((r) => r.status === "incomplete");
      const unverified = report.filter((r) => r.status === "empty-or-denied");
      const totalRows = report.reduce((sum, r) => sum + r.rows, 0);
      const exportedAt = new Date().toISOString();
      const exportId = newExportId();
      const manifest = {
        export_id: exportId,
        exported_at: exportedAt,
        status: overall,
        complete: overall === "complete",
        snapshot: {
          // What "the same snapshot" rests on, so a reader of the file can
          // judge the claim instead of taking the row count for proof.
          rule: "كل صفحة بتقرأ عدد الصفوف من الخادم، والأرقام لازم تتصل من غير تكرار، والعدد بيتقرأ تاني بعد آخر صفحة",
          tables: report.map((r) => ({
            table: r.table,
            status: r.status,
            rows: r.rows,
            total: r.total,
            reason: r.reason,
            ...(r.error ? { error: r.error } : {}),
          })),
        },
        tables: report.map((r) => ({
          table: r.table,
          label: r.label,
          rows: r.rows,
          total: r.total,
          status: r.status,
          reason: r.reason,
          ...(r.error ? { error: r.error } : {}),
        })),
      };

      const fileName = `backup_${format(new Date(), "yyyy-MM-dd_HH-mm")}${overallFileSuffix(overall)}`;

      if (exportFormat === "excel") {
        const XLSX = await import("xlsx");
        const workbook = buildBackupWorkbook(XLSX as unknown as XlsxLike, {
          report,
          data: allData,
          exportedAt,
          exportId,
        });
        XLSX.writeFile(workbook as never, `${fileName}.xlsx`);
      } else {
        const payload = { _meta: manifest, ...allData };
        const blob = new Blob([JSON.stringify(payload, null, 2)], {
          type: "application/json",
        });
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = `${fileName}.json`;
        a.click();
        URL.revokeObjectURL(url);
      }

      setExportReport(report);
      if (overall === "incomplete") {
        toast.error(
          `التصدير ناقص: ${failed.length} من ${report.length} جدول لم يُقرأ بالكامل`,
        );
      } else if (overall === "unverified") {
        toast.warning(
          `التصدير غير متحقَّق: ${unverified.length} من ${report.length} جدول رجع فاضي أو غير مصرّح`,
        );
      } else {
        toast.success(
          `تم تصدير النسخة الاحتياطية: ${report.length} جدول كامل، ${formatNumber(
            totalRows,
          )} صف`,
        );
      }
    } catch (error) {
      logErrorSafely("BackupTab", error);
      toast.error("فشل التصدير");
    } finally {
      setIsExporting(false);
    }
  };

  const handleFileSelect = async (
    event: React.ChangeEvent<HTMLInputElement>,
  ) => {
    const file = event.target.files?.[0];
    if (!file) return;

    try {
      if (file.name.endsWith(".json")) {
        const text = await file.text();
        const data = JSON.parse(text);
        setImportData(data);
        setShowImportDialog(true);
      } else if (file.name.endsWith(".xlsx")) {
        const buffer = await file.arrayBuffer();
        const XLSX = await import("xlsx");
        const workbook = XLSX.read(buffer, { type: "array" });
        const data: Record<string, any[]> = {};

        for (const sheetName of workbook.SheetNames) {
          const tableName =
            tables.find((t) => t.label === sheetName)?.name || sheetName;
          const worksheet = workbook.Sheets[sheetName];
          // The export writes a marker block above each sheet's header row;
          // this reads the table rows and leaves the marker behind.
          data[tableName] = readTableSheetRows(
            XLSX as unknown as XlsxLike,
            worksheet,
          );
        }

        setImportData(data);
        setShowImportDialog(true);
      } else {
        toast.error("صيغة الملف غير مدعومة. يرجى استخدام JSON أو Excel.");
      }
    } catch (error) {
      logErrorSafely("BackupTab", error);
      toast.error("فشل قراءة الملف");
    } finally {
      if (fileInputRef.current) {
        fileInputRef.current.value = "";
      }
    }
  };

  // Find matching record using composite keys
  const findMatchingRecord = useCallback(
    async (
      tableName: string,
      record: any,
      matchKeys: string[],
    ): Promise<any | null> => {
      // Build query conditions from match keys that have values
      const conditions: Record<string, any> = {};
      let hasValidCondition = false;

      for (const key of matchKeys) {
        if (
          record[key] !== undefined &&
          record[key] !== null &&
          record[key] !== ""
        ) {
          conditions[key] = record[key];
          hasValidCondition = true;
        }
      }

      if (!hasValidCondition) return null;

      let query = supabase.from(tableName as never).select("id");

      for (const [key, value] of Object.entries(conditions)) {
        query = query.eq(key, value);
      }

      const { data } = await query.limit(1).maybeSingle();
      return data;
    },
    [],
  );

  const handleSmartImport = async (mode: ImportMode) => {
    if (!importData) return;

    setIsImporting(true);
    const results: ImportResult[] = [];

    try {
      for (const [tableName, records] of Object.entries(importData)) {
        const tableConfig = tables.find((t) => t.name === tableName);
        if (!tableConfig || !records || records.length === 0) continue;

        const result: ImportResult = {
          table: tableName,
          tableLabel: tableConfig.label,
          inserted: 0,
          updated: 0,
          skipped: 0,
          errors: 0,
        };

        for (const record of records) {
          try {
            // Remove system fields that shouldn't be imported
            const { id, created_at, updated_at, ...cleanRecord } = record;

            // Find matching record using composite keys
            const existing = await findMatchingRecord(
              tableName,
              record,
              tableConfig.matchKeys,
            );

            if (existing) {
              // Record exists
              if (mode === "replace") {
                // Replace: update with new data
                const { error } = await supabase
                  .from(tableName as never)
                  .update(cleanRecord as never)
                  .eq("id", existing.id);

                if (error) {
                  result.errors++;
                } else {
                  result.updated++;
                }
              } else if (mode === "merge") {
                // Merge: update only non-null fields
                const mergedData = { ...cleanRecord };
                // Keep existing values for null/empty fields
                Object.keys(mergedData).forEach((key) => {
                  if (
                    mergedData[key] === null ||
                    mergedData[key] === "" ||
                    mergedData[key] === undefined
                  ) {
                    delete mergedData[key];
                  }
                });

                if (Object.keys(mergedData).length > 0) {
                  const { error } = await supabase
                    .from(tableName as never)
                    .update(mergedData as never)
                    .eq("id", existing.id);

                  if (error) {
                    result.errors++;
                  } else {
                    result.updated++;
                  }
                } else {
                  result.skipped++;
                }
              } else {
                // Skip duplicates
                result.skipped++;
              }
            } else {
              // No match found - insert new record
              const { error } = await supabase
                .from(tableName as never)
                .insert(cleanRecord as never);

              if (error) {
                result.errors++;
              } else {
                result.inserted++;
              }
            }
          } catch (err) {
            logErrorSafely("BackupTab import record", err);
            result.errors++;
          }
        }

        results.push(result);
      }

      setImportResults(results);
      queryClient.invalidateQueries();

      // Calculate totals
      const totalInserted = results.reduce((sum, r) => sum + r.inserted, 0);
      const totalUpdated = results.reduce((sum, r) => sum + r.updated, 0);
      const totalSkipped = results.reduce((sum, r) => sum + r.skipped, 0);
      const totalErrors = results.reduce((sum, r) => sum + r.errors, 0);

      if (totalErrors === 0) {
        toast.success(
          `تم الاستيراد بنجاح: ${totalInserted} جديد، ${totalUpdated} محدّث، ${totalSkipped} متجاهل`,
        );
      } else {
        toast.warning(
          `الاستيراد: ${totalInserted} جديد، ${totalUpdated} محدّث، ${totalErrors} أخطاء`,
        );
      }
    } catch (error) {
      logErrorSafely("BackupTab", error);
      toast.error(getSafeErrorMessage(error));
    } finally {
      setIsImporting(false);
      setShowImportDialog(false);
      setImportData(null);
    }
  };

  const getImportStats = () => {
    if (!importData) return [];
    return Object.entries(importData)
      .filter(([name]) => tables.find((t) => t.name === name))
      .map(([name, records]) => ({
        tableName: name,
        tableLabel: tables.find((t) => t.name === name)?.label || name,
        recordCount: records.length,
      }));
  };

  const unreadableCounts = Object.values(tableCounts).filter(
    (c) => c === -1,
  ).length;
  const totalRecords = Object.values(tableCounts).reduce(
    (sum, c) => sum + Math.max(c, 0),
    0,
  );
  const exportFailed = (exportReport ?? []).filter(
    (r) => r.status === "incomplete",
  );
  const exportUnverified = (exportReport ?? []).filter(
    (r) => r.status === "empty-or-denied",
  );
  const exportSucceeded = (exportReport ?? []).filter(
    (r) => r.status === "complete",
  );
  const exportOverall = exportReport ? overallStatus(exportReport) : null;

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Database className="h-5 w-5" />
            النسخ الاحتياطي والتصدير
          </CardTitle>
          <CardDescription>
            تصدير واستيراد بيانات النظام بشكل ذكي مع المطابقة التلقائية
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-6">
          <div className="flex items-center justify-between p-3 bg-muted rounded-lg">
            <span>إجمالي السجلات</span>
            <span className="font-bold">
              {unreadableCounts > 0
                ? `${formatNumber(totalRecords)}+`
                : formatNumber(totalRecords)}
            </span>
          </div>
          {unreadableCounts > 0 && (
            <p className="text-xs text-muted-foreground">
              تعذّر قراءة عدد {unreadableCounts} جدول، فالإجمالي أعلى من المعروض.
            </p>
          )}
          {unreadableCounts === 0 &&
            Object.values(tableCounts).some((c) => c === 0) && (
              <p className="text-xs text-muted-foreground">
                الجداول اللي عددها صفر إما فارغة فعلًا أو محجوبة بصلاحيات القراءة
                — التصدير بيسمّيها «فارغ أو غير مصرّح» بدل ما يعدّها فاضية.
              </p>
            )}

          <div className="flex gap-2">
            <Button
              variant="outline"
              size="sm"
              onClick={() => setSelectedTables(tables.map((t) => t.name))}
            >
              تحديد الكل
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={() => setSelectedTables([])}
            >
              إلغاء الكل
            </Button>
          </div>

          {isLoading ? (
            <Skeleton className="h-48 w-full" />
          ) : (
            <ScrollArea className="h-48">
              <div className="grid grid-cols-2 gap-2">
                {tables.map((table) => (
                  <div
                    key={table.name}
                    className={`flex items-center justify-between p-2 rounded border cursor-pointer transition-colors ${
                      selectedTables.includes(table.name)
                        ? "border-primary bg-primary/5"
                        : "hover:bg-muted/50"
                    }`}
                    onClick={() => toggleTable(table.name)}
                  >
                    <div className="flex items-center gap-2">
                      <Checkbox checked={selectedTables.includes(table.name)} />
                      <TableIcon className="h-4 w-4 text-muted-foreground" />
                      <span className="text-sm">{table.label}</span>
                    </div>
                    <span className="text-xs text-muted-foreground">
                      {tableCounts[table.name] === -1
                        ? "تعذّر القراءة"
                        : formatNumber(tableCounts[table.name] ?? 0)}
                    </span>
                  </div>
                ))}
              </div>
            </ScrollArea>
          )}

          <div className="flex gap-4">
            <Button
              variant={exportFormat === "excel" ? "default" : "outline"}
              onClick={() => setExportFormat("excel")}
            >
              <FileSpreadsheet className="h-4 w-4 ms-2" />
              Excel
            </Button>
            <Button
              variant={exportFormat === "json" ? "default" : "outline"}
              onClick={() => setExportFormat("json")}
            >
              <FileJson className="h-4 w-4 ms-2" />
              JSON
            </Button>
          </div>

          <div className="flex flex-col sm:flex-row gap-3">
            <Button
              onClick={handleExport}
              disabled={isExporting || selectedTables.length === 0}
              className="flex-1"
            >
              {isExporting ? (
                <Loader2 className="h-4 w-4 ms-2 animate-spin" />
              ) : (
                <Download className="h-4 w-4 ms-2" />
              )}
              تصدير النسخة الاحتياطية
            </Button>

            <input
              type="file"
              ref={fileInputRef}
              className="hidden"
              accept=".json,.xlsx"
              onChange={handleFileSelect}
            />
            <Button
              variant="outline"
              onClick={() => fileInputRef.current?.click()}
              disabled={isImporting}
              className="flex-1"
            >
              {isImporting ? (
                <Loader2 className="h-4 w-4 ms-2 animate-spin" />
              ) : (
                <Upload className="h-4 w-4 ms-2" />
              )}
              استيراد نسخة احتياطية
            </Button>
          </div>

          {/* Export Results Summary: shown before the user can call it done */}
          {exportReport && exportReport.length > 0 && (
            <Alert
              variant={exportFailed.length > 0 ? "destructive" : "default"}
            >
              {exportOverall === "complete" ? (
                <CheckCircle className="h-4 w-4" />
              ) : (
                <AlertTriangle className="h-4 w-4" />
              )}
              <AlertDescription>
                <div className="space-y-2 mt-2">
                  <p className="font-medium">
                    {exportOverall === "complete" &&
                      `تم تصدير ${exportSucceeded.length} جدول كامل`}
                    {exportOverall === "unverified" &&
                      `تم تصدير ${exportReport.length} جدول — ${exportUnverified.length} جدول رجع فاضي أو غير مصرّح، فمش دليل إنه فاضي`}
                    {exportOverall === "incomplete" &&
                      `تم تصدير ${exportSucceeded.length} من ${exportReport.length} جدول — ${exportFailed.length} جدول لم يُقرأ بالكامل`}
                  </p>
                  <div className="space-y-1">
                    {exportReport.map((r) => (
                      <div
                        key={r.table}
                        className="flex items-center gap-2 text-sm"
                      >
                        <span className="min-w-24">{r.label}:</span>
                        <span className="text-muted-foreground">
                          {formatNumber(r.rows)} صف
                          {r.total !== null
                            ? ` من ${formatNumber(r.total)}`
                            : " — العدد الإجمالي غير مبلّغ"}
                        </span>
                        {r.status === "complete" && (
                          <span className="text-emerald-600 dark:text-emerald-400">
                            كامل
                          </span>
                        )}
                        {r.status === "empty-or-denied" && (
                          <span className="text-amber-600 dark:text-amber-400">
                            فارغ أو غير مصرّح
                          </span>
                        )}
                        {r.status === "incomplete" && (
                          <span className="text-destructive">
                            ناقص —{" "}
                            {r.reason === "page-error"
                              ? describeExportError(r.error)
                              : reasonText(r.reason)}
                          </span>
                        )}
                      </div>
                    ))}
                  </div>
                </div>
              </AlertDescription>
            </Alert>
          )}

          {/* Import Results Summary */}
          {importResults && importResults.length > 0 && (
            <Alert>
              <CheckCircle className="h-4 w-4" />
              <AlertDescription>
                <div className="space-y-2 mt-2">
                  <p className="font-medium">نتائج الاستيراد:</p>
                  {importResults.map((result) => (
                    <div
                      key={result.table}
                      className="flex items-center gap-3 text-sm"
                    >
                      <span className="min-w-24">{result.tableLabel}:</span>
                      {result.inserted > 0 && (
                        <span className="text-emerald-600 dark:text-emerald-400">
                          +{result.inserted} جديد
                        </span>
                      )}
                      {result.updated > 0 && (
                        <span className="text-blue-600 dark:text-blue-400">
                          ↻{result.updated} محدّث
                        </span>
                      )}
                      {result.skipped > 0 && (
                        <span className="text-muted-foreground">
                          ⊘{result.skipped} متجاهل
                        </span>
                      )}
                      {result.errors > 0 && (
                        <span className="text-destructive">
                          ✕{result.errors} خطأ
                        </span>
                      )}
                    </div>
                  ))}
                </div>
              </AlertDescription>
            </Alert>
          )}
        </CardContent>
      </Card>

      {/* Smart Import Options Dialog */}
      <ImportOptionsDialog
        open={showImportDialog}
        onOpenChange={(open) => {
          setShowImportDialog(open);
          if (!open) {
            setImportData(null);
          }
        }}
        importStats={getImportStats()}
        isImporting={isImporting}
        onConfirm={(mode) => handleSmartImport(mode)}
      />
    </>
  );
}
