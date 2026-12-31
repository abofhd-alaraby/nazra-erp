-- GUARD-TENANT — تصحيح حارسين بيتخطوا بصمت لما مفيش مستأجر.
--
-- العيب المقاس: _has_posted_journal بتفلتر
--   tenant_id = COALESCE(_tenant_id, public.get_current_tenant())
-- ولما مفيش مستأجر بتبقى tenant_id = NULL ⇒ الشرط دائمًا false ⇒ الحارس بيتخطى **وهو مبسوط**.
--
-- الدليل:
--   invoices: تعديل subtotal بجلسة مستخدم → مرفوض · بلا مستأجر → بيعدّي (60,100 → 60,200)
--   expenses: تعديل amount  بجلسة مستخدم → مرفوض · بلا مستأجر → بيعدّي (14,000 → 14,001)
--
-- الحارس التالت prevent_posted_payment_mutation **سليم** لأنه بيمرّر OLD.tenant_id — وده النمط الصح.
--
-- الإصلاح: تمرير tenant_id من الصف نفسه. سطر واحد في كل دالة. مفيش تغيير تاني.

begin;

-- ٠) توقيع الثلاث وسائط — لازم موجود في الشجرة، مش على المنشورة بس.
--
-- تصحيح ٢٠٢٦-١٢-٣١: المنشورة فيها _has_posted_journal(text, uuid, uuid) مع
-- _tenant_id uuid DEFAULT NULL، والشجرة فيها (text, uuid) بس. النداءات الأربعة تحت
-- بتلات وسائط، فالبناء بينجح (PL/pgSQL مش بيحل التوقيع وقت الإنشاء) والنداء بيفشل
-- وقت التشغيل: function public._has_posted_journal(unknown, uuid, uuid) does not exist.
--
-- الحل: توقيع واحد في البيئتين — (text, uuid, uuid DEFAULT NULL). الـ2-arg بيتشال
-- لو موجود عشان مايبقاش فيه غموض على النداءات القديمة؛ والـDEFAULT بيخلي
-- COALESCE(NULL, get_current_tenant()) = get_current_tenant() يعني نفس سلوكه بالظبط.
drop function if exists public._has_posted_journal(text, uuid);

create or replace function public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid default null)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $hpj$
  select exists (
    select 1 from public.journals
     where source_type = _source_type
       and source_id = _source_id
       and tenant_id = coalesce(_tenant_id, public.get_current_tenant())
       and coalesce(is_posted, false) = true
  );
$hpj$;

revoke all on function public._has_posted_journal(text, uuid, uuid) from public;
revoke all on function public._has_posted_journal(text, uuid, uuid) from anon;
grant execute on function public._has_posted_journal(text, uuid, uuid) to authenticated;
grant execute on function public._has_posted_journal(text, uuid, uuid) to service_role;

CREATE OR REPLACE FUNCTION public.prevent_approved_invoice_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('invoice', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف فاتورة لها قيد محاسبي مرحّل. استخدم void_invoice بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  -- UPDATE: allow only specific status transitions and benign fields
  IF public._has_posted_journal('invoice', NEW.id, NEW.tenant_id) THEN
    -- Allow void path: status -> cancelled (handled by void_invoice RPC) and notes/rejection_reason
    IF (NEW.subtotal IS DISTINCT FROM OLD.subtotal)
       OR (NEW.total_amount IS DISTINCT FROM OLD.total_amount)
       OR (NEW.tax_amount IS DISTINCT FROM OLD.tax_amount)
       OR (NEW.discount_amount IS DISTINCT FROM OLD.discount_amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_number IS DISTINCT FROM OLD.invoice_number)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لفاتورة مرحّلة. استخدم void_invoice ثم أنشئ فاتورة جديدة.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_posted_expense_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('expense', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف مصروف مرحّل محاسبياً.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('expense', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.category_id IS DISTINCT FROM OLD.category_id)
       OR (NEW.expense_date IS DISTINCT FROM OLD.expense_date)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.expense_number IS DISTINCT FROM OLD.expense_number)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لمصروف مرحّل.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

commit;
