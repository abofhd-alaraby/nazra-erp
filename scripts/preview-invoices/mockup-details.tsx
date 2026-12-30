/**
 * PROPOSAL MOCKUP — invoice details screen, compressed.
 * Static fixture data. Nothing here talks to a database and nothing here is part
 * of the app: the real screen is src/pages/invoices/InvoiceDetailsPage.tsx.
 *
 * What changed against the current screen:
 *   - the four KPI cards (إجمالي / مدفوع / متبقي / عدد البنود) are gone; the same
 *     three money facts sit on one line inside the header card, over the payment bar
 *   - the pipeline card and the overdue alert stay as they are (not shown here)
 *   - activity log and attachments become two compact rows in one card, not two cards
 */
import "../../src/styles.css";
import { createRoot } from "react-dom/client";
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CardDescription,
} from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { Progress } from "@/components/ui/progress";
import { formatCurrency, formatNumber } from "@/lib/format";
import {
  Receipt,
  User,
  Calendar,
  Clock,
  FileText,
  Printer,
  Copy,
  Pencil,
  CreditCard,
  Shield,
  ChevronLeft,
  Paperclip,
  Activity,
} from "lucide-react";

const params = new URLSearchParams(window.location.search);
if (params.get("theme") === "dark")
  document.documentElement.classList.add("dark");

const invoice = {
  number: "INV-TEST-0001",
  customer: "عميل تجريبي ١",
  issued: "2026-12-01",
  due: "2026-12-31",
  order: "SO-TEST-0007",
  paymentStatus: "مدفوعة جزئياً",
  approvalStatus: "معتمدة",
};

const items = [
  { name: "منتج تجريبي ١", qty: 30, price: 1500, discount: 0, total: 45000 },
  { name: "منتج تجريبي ٢", qty: 10, price: 2500, discount: 0, total: 25000 },
  { name: "منتج تجريبي ٣", qty: 5, price: 3100, discount: 0, total: 15500 },
];

const payments = [
  {
    number: "PAY-TEST-0001",
    date: "2026-12-05",
    amount: 43000,
    method: "تحويل بنكي",
    ref: "TRX-0001",
  },
];

const total = items.reduce((sum, item) => sum + item.total, 0);
const paid = payments.reduce((sum, payment) => sum + payment.amount, 0);
const remaining = total - paid;
const progress = Math.round((paid / total) * 100);

function Mockup() {
  return (
    <div className="mx-auto max-w-5xl space-y-4">
      <p className="text-xs text-muted-foreground">
        نموذج مقترح لشاشة التفاصيل بعد الضغط — بيانات تجريبية ثابتة، مش الشاشة
        الحالية
      </p>

      {/* 1. header: identity, dates, actions, money — one card */}
      <Card className="overflow-hidden">
        <CardContent className="p-4 md:p-5">
          <div className="flex flex-col gap-4 lg:flex-row lg:items-start lg:justify-between">
            <div className="flex min-w-0 items-start gap-3">
              <div className="rounded-xl bg-primary/10 p-2.5">
                <Receipt className="h-6 w-6 text-primary" />
              </div>
              <div className="min-w-0">
                <div className="flex flex-wrap items-center gap-2">
                  <h1 className="font-mono text-lg font-bold">
                    {invoice.number}
                  </h1>
                  <Badge className="bg-warning text-warning-foreground">
                    {invoice.paymentStatus}
                  </Badge>
                  <Badge className="bg-success text-success-foreground">
                    <Shield className="ms-1 h-3 w-3" />
                    {invoice.approvalStatus}
                  </Badge>
                </div>
                <div className="mt-1 flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-muted-foreground">
                  <span className="flex items-center gap-1">
                    <User className="h-3.5 w-3.5" />
                    {invoice.customer}
                  </span>
                  <span className="flex items-center gap-1">
                    <Calendar className="h-3.5 w-3.5" />
                    إصدار {invoice.issued}
                  </span>
                  <span className="flex items-center gap-1">
                    <Clock className="h-3.5 w-3.5" />
                    استحقاق {invoice.due}
                  </span>
                  <span className="flex items-center gap-1">
                    <FileText className="h-3.5 w-3.5" />
                    {invoice.order}
                  </span>
                </div>
              </div>
            </div>

            <div className="flex flex-wrap gap-2">
              <Button variant="outline" size="sm">
                <Printer className="ms-2 h-4 w-4" />
                طباعة
              </Button>
              <Button variant="outline" size="sm">
                <Copy className="ms-2 h-4 w-4" />
                نسخ
              </Button>
              <Button variant="outline" size="sm">
                <Pencil className="ms-2 h-4 w-4" />
                تعديل
              </Button>
              <Button size="sm">
                <CreditCard className="ms-2 h-4 w-4" />
                تسجيل دفعة
              </Button>
            </div>
          </div>

          {/* the money facts that used to be four cards, on one line */}
          <div className="mt-4 space-y-3 rounded-lg border bg-muted/30 px-4 py-3">
            <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
              <div className="whitespace-nowrap">
                <span className="text-xs text-muted-foreground">
                  إجمالي الفاتورة
                </span>
                <div className="text-lg font-bold">{formatCurrency(total)}</div>
              </div>
              <div className="whitespace-nowrap">
                <span className="text-xs text-muted-foreground">المدفوع</span>
                <div className="text-lg font-bold text-success">
                  {formatCurrency(paid)}
                </div>
              </div>
              <div className="whitespace-nowrap">
                <span className="text-xs text-muted-foreground">المتبقي</span>
                <div className="text-lg font-bold text-destructive">
                  {formatCurrency(remaining)}
                </div>
              </div>
              <div className="whitespace-nowrap">
                <span className="text-xs text-muted-foreground">البنود</span>
                <div className="text-lg font-bold">
                  {formatNumber(items.length)}
                </div>
              </div>
            </div>
            <div className="flex items-center gap-3">
              <span className="whitespace-nowrap text-xs text-muted-foreground">
                نسبة السداد
              </span>
              <Progress value={progress} className="h-1.5 flex-1" />
              <span className="whitespace-nowrap text-xs font-medium">
                {progress}%
              </span>
            </div>
          </div>
        </CardContent>
      </Card>

      {/* 2. items + totals in one card */}
      <Card>
        <CardHeader className="p-4 pb-2">
          <CardTitle className="text-base">بنود الفاتورة</CardTitle>
          <CardDescription>تفاصيل المنتجات في هذه الفاتورة</CardDescription>
        </CardHeader>
        <CardContent className="p-4 pt-0">
          <div className="overflow-hidden rounded-lg border">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead className="text-start">المنتج</TableHead>
                  <TableHead className="text-start">الكمية</TableHead>
                  <TableHead className="text-start">سعر الوحدة</TableHead>
                  <TableHead className="text-start">الخصم</TableHead>
                  <TableHead className="text-start">الإجمالي</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {items.map((item) => (
                  <TableRow key={item.name}>
                    <TableCell className="font-medium">{item.name}</TableCell>
                    <TableCell>{formatNumber(item.qty)}</TableCell>
                    <TableCell>{formatCurrency(item.price)}</TableCell>
                    <TableCell>{item.discount}%</TableCell>
                    <TableCell className="font-medium">
                      {formatCurrency(item.total)}
                    </TableCell>
                  </TableRow>
                ))}
                <TableRow className="bg-muted/40 hover:bg-muted/40">
                  <TableCell colSpan={5} className="py-2">
                    <div className="flex flex-wrap items-center justify-end gap-x-6 gap-y-1 text-sm">
                      <span className="text-muted-foreground">
                        المجموع الفرعي{" "}
                        <span className="font-medium text-foreground">
                          {formatCurrency(total)}
                        </span>
                      </span>
                      <span className="text-muted-foreground">
                        الخصم{" "}
                        <span className="font-medium text-foreground">
                          {formatCurrency(0)}
                        </span>
                      </span>
                      <span className="text-muted-foreground">
                        الضريبة{" "}
                        <span className="font-medium text-foreground">
                          {formatCurrency(0)}
                        </span>
                      </span>
                      <span className="font-bold">
                        الإجمالي {formatCurrency(total)}
                      </span>
                    </div>
                  </TableCell>
                </TableRow>
              </TableBody>
            </Table>
          </div>
        </CardContent>
      </Card>

      {/* 3. payments */}
      <Card>
        <CardHeader className="flex flex-row items-center justify-between p-4 pb-2">
          <div>
            <CardTitle className="text-base">سجل المدفوعات</CardTitle>
            <CardDescription>جميع المدفوعات المسجلة</CardDescription>
          </div>
          <Button variant="outline" size="sm">
            <CreditCard className="ms-2 h-4 w-4" />
            تسجيل دفعة
          </Button>
        </CardHeader>
        <CardContent className="p-4 pt-0">
          <div className="overflow-hidden rounded-lg border">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead className="text-start">رقم الدفعة</TableHead>
                  <TableHead className="text-start">التاريخ</TableHead>
                  <TableHead className="text-start">المبلغ</TableHead>
                  <TableHead className="text-start">طريقة الدفع</TableHead>
                  <TableHead className="text-start">رقم المرجع</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {payments.map((payment) => (
                  <TableRow key={payment.number}>
                    <TableCell className="font-mono text-xs">
                      {payment.number}
                    </TableCell>
                    <TableCell>{payment.date}</TableCell>
                    <TableCell className="font-medium">
                      {formatCurrency(payment.amount)}
                    </TableCell>
                    <TableCell>{payment.method}</TableCell>
                    <TableCell className="font-mono text-xs">
                      {payment.ref}
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>
        </CardContent>
      </Card>

      {/* 4. activity + attachments as two rows of one card */}
      <Card>
        <CardContent className="divide-y p-0">
          <button
            type="button"
            className="flex w-full items-center justify-between px-4 py-3 text-sm hover:bg-muted/40"
          >
            <span className="flex items-center gap-2">
              <Activity className="h-4 w-4 text-muted-foreground" />
              سجل النشاط<span className="text-muted-foreground">(٤)</span>
            </span>
            <ChevronLeft className="h-4 w-4 text-muted-foreground" />
          </button>
          <button
            type="button"
            className="flex w-full items-center justify-between px-4 py-3 text-sm hover:bg-muted/40"
          >
            <span className="flex items-center gap-2">
              <Paperclip className="h-4 w-4 text-muted-foreground" />
              المستندات والمرفقات
              <span className="text-muted-foreground">(٢)</span>
            </span>
            <ChevronLeft className="h-4 w-4 text-muted-foreground" />
          </button>
        </CardContent>
      </Card>
    </div>
  );
}

createRoot(document.getElementById("root")!).render(
  <div className="min-h-screen bg-background px-4 py-4 text-foreground">
    <Mockup />
  </div>,
);
