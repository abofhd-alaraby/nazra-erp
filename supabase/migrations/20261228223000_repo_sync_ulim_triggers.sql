-- repo_sync_ulim_triggers v2 — التريجرين اللي بيعتمدوا على عيلة ulim_*.
-- منفصل عن ميجريشن الدوال بقصد: الدوال مزامنة تعريف، والتريجرين بيغيّروا سلوك الإدخال.
--
-- v2: drop trigger if exists قبل كل create — التريجرين موجودين على المنشورة،
--     وCREATE TRIGGER بلا drop بيفشل بـ"already exists". النسخة الأولى كانت هتفشل هناك.
--
-- ملاحظة تسليم: التريجرين موجودين على المنشورة ومش في الريبو، فقاعدة مبنية من الريبو
-- ناقصة حارس سقف الفاتورة وحارس سقف ائتمان العميل — وغيابهم صامت.
-- ولا ننسى: الحارسين شغالين وبيمنعوا صفر حاجة لأن مفيش سقف مضبوط ولا سقف بيطال الأدمن.
-- اللي الملف ده بيعمله إن الكود يبقى موجود في الريبو، مش إن الحدود تبقى مفروضة.
--
-- لا begin ولا commit.

drop trigger if exists zzz_guard_invoice_ceiling on public.invoices;
create trigger zzz_guard_invoice_ceiling
  before insert or update of total_amount on public.invoices
  for each row execute function public.ulim_guard_invoice_ceiling();

drop trigger if exists zzz_guard_customer_credit_ceiling on public.customers;
create trigger zzz_guard_customer_credit_ceiling
  before insert or update of credit_limit on public.customers
  for each row execute function public.ulim_guard_customer_credit_ceiling();
