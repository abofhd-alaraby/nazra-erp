-- تراجع 20270102153000.
--
-- الحزمة دي بتسجّل تعريف كائن موجود على المنشورة أصلًا (الدالة والتريجر)، ومش بتغيّر
-- سلوكه: التطبيق على المنشورة بيعيد كتابة نفس الجسم ونفس التريجر.
--
-- فالتراجع هنا بيرجّع التعريف المنشور بالحرف (نفس الجسم ونفس التريجر) — يعني عملية
-- لا تغيّر شيئًا على المنشورة، وبترجّع بناءً فيه الكائن لتعريفه المنشور.
--
-- التعريف المنشور:
--   owner = postgres · acl = {postgres=X/postgres,service_role=X/postgres}
--   proconfig = search_path=public
--   md5(prosrc) = c367c2869621d9a8fc87e47fdb07ae24 · length = 1519
--   md5 بعد تطبيع المسافات = f70c47a51042ec994540dcf279376164
--   التريجر: trg_nz_collect_cash_invoice AFTER UPDATE OF status, approval_status ON public.invoices FOR EACH ROW · enabled=O
--
-- لا BEGIN/COMMIT هنا: المشغّل بيملك المعاملة.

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

-- إزالة الميزة بالكامل (مش التراجع) — مش جزء من التراجع، ومتتنفذش على المنشورة بلا قرار:
--   drop trigger if exists trg_nz_collect_cash_invoice on public.invoices;
--   drop function if exists public.nz_collect_cash_invoice_on_approval();
