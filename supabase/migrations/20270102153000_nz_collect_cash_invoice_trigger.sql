-- 20270102153000 · تريجر تحصيل الفاتورة النقدية عند الاعتماد — تسجيل تعريف حيّ
--
-- العيب اللي الملف ده بيقفله: nz_collect_cash_invoice_on_approval موجودة على المنشورة
-- ومش موجودة في المستودع خالص (صفر إشارة لاسمها في supabase/ و src/). وهي كاتب فلوس:
-- أول ما فاتورة نقدية تتاعمد، بتكتب صف دفعة وقيد عبر _payment_row_and_journal بمبلغ
-- total_amount - paid_amount. يعني أي بناء من المستودع بيطلع التريجر من الدنيا،
-- والفاتورة النقدية بتتاعمد بلا تحصيل وبلا قيد — بالصمت، وبسلوك مختلف عن المنشورة.
--
-- التعريف المنشور قبل الحزمة (pg_get_functiondef + pg_proc، قراءة فقط):
--   owner = postgres
--   acl = {postgres=X/postgres,service_role=X/postgres}
--   proconfig = search_path=public
--   md5(prosrc) = c367c2869621d9a8fc87e47fdb07ae24 · length = 1519
--   ملاحظة مقيسة: إعادة الإنشاء من نص pg_get_functiondef بترجّع prosrc أقصر ٦ محارف
--   (سطور فاضية بتتشال). md5 بعد تطبيع المسافات متطابق: f70c47a51042ec994540dcf279376164
--   على المنشورة وعلى البناء. الاختبار بيقيس البصمة المطبَّعة، مش الخام.
--   RETURNS trigger · LANGUAGE plpgsql · SECURITY DEFINER
--
-- التريجر المنشور:
--   trg_nz_collect_cash_invoice AFTER UPDATE OF status, approval_status ON public.invoices
--   FOR EACH ROW · enabled = O
--
-- التبعيات: public.is_approved_invoice (موجودة في المستودع، 20261209130000) و
-- public._payment_row_and_journal (موجودة في المستودع، 20270102080000). مفيش كائن
-- جديد بيتعمل هنا، ومفيش كائن بيتشال.
--
-- شرط التطبيق: لازم يتطبق جوه معاملة واحدة — ممنوع autocommit.
--   drop trigger و create trigger جملتين منفصلتين. لو الرانر لفّهم في معاملة واحدة
--   (supabase db push / db reset)، الصفر بينهم غير مرئي ومفيش لحظة بلا حارس.
--   لو اتطبقوا autocommit سطر سطر، فيه نافذة فاتورة نقدية تتاعمد بلا تحصيل.
--
-- وقفل الجدول: drop + create بياخدوا ACCESS EXCLUSIVE على public.invoices لحظة الـDDL.
--   قصير، بس بيمنع الكتابة على الفواتير في اللحظة دي.
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

CREATE OR REPLACE FUNCTION public.nz_collect_cash_invoice_on_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_register uuid;
  v_count int;
  v_amount numeric(15,2);
begin
  if not (public.is_approved_invoice(NEW.status, NEW.approval_status)
          and not public.is_approved_invoice(OLD.status, OLD.approval_status)) then
    return NEW;
  end if;
  if coalesce(NEW.payment_method::text, '') <> 'cash' then
    return NEW;
  end if;
  -- عمود status على payments بيتضاف في حزمة الإصلاح، مش في المخطط الأساسي:
  -- الشرط هنا وجود أي دفعة على الفاتورة، مش حالتها.
  if exists (select 1 from public.payments p where p.invoice_id = NEW.id) then
    return NEW;
  end if;
  v_amount := round(coalesce(NEW.total_amount,0) - coalesce(NEW.paid_amount,0), 2);
  if v_amount <= 0 then
    return NEW;
  end if;
  -- الفاتورة مالهاش عمود خزنة، فالخزنة بتتحدد بقاعدة واحدة: خزنة نشطة واحدة.
  -- لو فيه أكتر من واحدة، التحصيل ميتخمّنش: الفاتورة تتاعتمد وتفضل مستحقة،
  -- والتحصيل يتم من شاشة الدفعات بعد اختيار الصندوق.
  select count(*) into v_count from public.cash_registers r
   where r.tenant_id = NEW.tenant_id and r.is_active;
  if v_count = 1 then
    select id into v_register from public.cash_registers r
     where r.tenant_id = NEW.tenant_id and r.is_active limit 1;
  else
    raise warning 'CASH_COLLECTION_DEFERRED: % خزنة نشطة — الفاتورة % اتاعتمدت وبلا تحصيل تلقائي', v_count, NEW.invoice_number;
    return NEW;
  end if;
  perform public._payment_row_and_journal(
    NEW.tenant_id, NEW.id, v_amount, 'cash', current_date, NULL,
    'دفعة تلقائية — فاتورة نقدية', v_register
  );
  return NEW;
end $function$;

-- التريجر: نفس التعريف المنشور بالحرف.
drop trigger if exists trg_nz_collect_cash_invoice on public.invoices;

create trigger trg_nz_collect_cash_invoice
  after update of status, approval_status on public.invoices
  for each row
  execute function public.nz_collect_cash_invoice_on_approval();
