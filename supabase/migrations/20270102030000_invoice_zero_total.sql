-- 20270102030000 · الفاتورة بلا بنود: المسودة مسموحة، والاعتماد مرفوض
--
-- العيب اللي القيد الجديد كشفه: فاتورة بمجموع صفر بتوصل لطريق مسدود.
--   (١) قيد valid_entry_amounts بيرفض سطور القيد (0,0).
--   (٢) حارس APPROVED_WITHOUT_JOURNAL بيرفض فاتورة معتمدة بلا قيد.
-- يعني الاعتماد بيفشل، والفشل بييجي متأخر وبشكل مش مفهوم للمستخدم.
--
-- مكان الحارس: الاعتماد، مش الإنشاء. سببين:
--   * مسودة بمجموع صفر حالة عمل مشروعة — الفاتورة بتتكتب هيدر وبعدها بنود.
--   * فاتورة بخصم ١٠٠٪ إجماليها صفر وبنودها مش صفر، ودي فاتورة سليمة:
--     قيدها فيه إيراد ٢٠٠ وخصم مسموح به ٢٠٠، متوازن بمبالغ حقيقية.
-- فالشرط مش «الإجمالي أكبر من صفر»، الشرط «فيه بند واحد على الأقل بكمية أكبر من صفر».
--
-- الإشعار الدائن مش فاتورة: الحارس على public.invoices وحدها، فالإشعارات
-- الدائنة ما بتتأثرش بيه بحكم الجدول مش بحكم استثناء في الكود.
--
-- الفحص على المنشورة: صفر فاتورة بـ total_amount = 0 (من ١٧٥ فاتورة معتمدة).
--
-- الرسالة مقصودة تكون واضحة للمستخدم، مش 23514 من القيد.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

create or replace function private.nz_invoice_approval_guard()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  -- بس عند الانتقال لـ«معتمدة»، ومش عند أي تحديث تاني للصف.
  if coalesce(new.approval_status, '') = 'approved'
     and coalesce(old.approval_status, '') is distinct from 'approved' then
    if not exists (
      select 1
        from public.invoice_items i
       where i.invoice_id = new.id
         and coalesce(i.quantity, 0) > 0
    ) then
      raise exception 'INVOICE_ZERO_TOTAL: الفاتورة «%» بلا بنود — لازم بند واحد على الأقل بكمية أكبر من صفر قبل الاعتماد',
        coalesce(new.invoice_number, new.id::text)
        using errcode = 'NT002';
    end if;
  end if;
  return new;
end
$function$;

-- الحارس القديم كان بيقيس الإجمالي عند الإنشاء ويمنع المسودة والخصم الكامل.
drop trigger if exists trg_nz_invoice_total_guard on public.invoices;
drop function if exists private.nz_invoice_total_guard();

drop trigger if exists trg_nz_invoice_approval_guard on public.invoices;
create trigger trg_nz_invoice_approval_guard
  before update of approval_status on public.invoices
  for each row execute function private.nz_invoice_approval_guard();
