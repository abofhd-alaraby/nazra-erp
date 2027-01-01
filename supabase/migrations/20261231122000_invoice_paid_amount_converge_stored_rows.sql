-- 20261231122000_invoice_paid_amount_converge_stored_rows.sql
-- ============================================================================
-- سبب الملف: paid_amount وpayment_status عمودان محسوبان، والمصدر الوحيد لكتابتهما
-- هو public.recompute_invoice_paid_amount (من 20261209142300). الدالة بتتنادى من
-- تريجرات على payments وcredit_notes وtotal_amount — يعني بتصحّح الفاتورة لما
-- يحصل عليها حدث جديد. فاتورة اتخزنت غلط ومفيش عليها حدث جديد بتفضل غلط للأبد.
--
-- الملف ده بيمشي على الفواتير وينادي الدالة نفسها، ومش بيكتب العمودين بنفسه:
-- القيمة النهائية بتيجي من نفس المصدر الوحيد، ومفيش اشتقاق تاني مكرر هنا.
-- الدالة بتحدّث بس لما القيمة مختلفة، فالملف idempotent بطبيعته — التشغيل التاني
-- بيعدّي على نفس الصفوف وبيكتب صفر تحديث.
--
-- على قاعدة نضيفة: الدالة والجدول موجودين، وصفر فواتير ⇒ صفر تغيير.
-- على قاعدة فيها صف غلط: الصف بيتصلّح، وكل صف بيتغيّر بيطلع NOTICE بالاسم.
--
-- **الفواتير الملغية مش بتتلمس.** البلوك الأصلي في 20261209142300 كان بيصحّح صفين
-- بالـid وبيقول بالنص إن فاتورة ملغية أو فيها إشعار دائن مسودة مايصحّحهاش إصلاح.
-- الإصلاح ده بيمشي بالحالة مش بالـid، فبيحتفظ بنفس الحد: cancelled بتتخطى، وعددها
-- بيطلع في الـNOTICE عشان حد يقرر لو فيها صف غلط.
--
-- مش بيكتب صف في migration_log: الملف جديد والرانر بيسجّله بنفسه. الصف اللي في
-- 20261228261000 كان بيسجّل **نسخة تانية** من ملف موجود، ودي مش الحالة هنا.
--
-- مفيش تحكم معاملة ومفيش أمر psql: الرانر بيملك المعاملة (self-check قاعدتين 5 و8).
-- ============================================================================

do $converge$
declare
  v_fn        regprocedure;
  v_rows      integer := 0;
  v_changed   integer := 0;
  v_skipped   integer := 0;
  v_paid      numeric;
  v_status    public.payment_status;
  v_max_print integer := 50;
  r           record;
begin
  if to_regclass('public.invoices') is null then
    raise notice 'CONVERGE_SKIPPED: public.invoices مش موجود على القاعدة دي — مفيش حاجة تتحوّل';
    return;
  end if;

  v_fn := to_regprocedure('public.recompute_invoice_paid_amount(uuid,uuid)');
  if v_fn is null then
    -- السكوت هنا معناه ترحيل بيقول «تم» وهو ماعملش حاجة: القيمة بتتكتب من الدالة دي
    -- بس، ولو الدالة مش موجودة بالتوقيع ده مفيش تحويل آمن يتعمل. فشل صريح، مش NOTICE.
    -- errcode عمداً مش متحدد: أي كود غير الـ5 حروف بيرمي «invalid SQLSTATE» بنفسه.
    raise exception using
      message = 'CONVERGE_ABORT: public.recompute_invoice_paid_amount(uuid,uuid) مش موجودة على القاعدة دي',
      detail  = 'الترحيل ده بيعتمد على الدالة دي كمصدر وحيد لقيمة paid_amount. المتوقع: التوقيع (uuid, uuid) زي ما هو في 20261209142300. غيابها أو تغيّر توقيعها معناه إن التحويل مايقدرش يتعمل بأمان.',
      hint    = 'لو الدالة اتسمّت أو اتغيّر توقيعها، الترحيل ده محتاج نسخة جديدة تتبع التوقيع الجديد — مش تخطي صامت.';
  end if;

  for r in
    select i.id, i.invoice_number, i.status, i.paid_amount, i.payment_status
      from public.invoices i
     order by i.invoice_number
  loop
    v_rows := v_rows + 1;

    if r.status = 'cancelled' then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    perform public.recompute_invoice_paid_amount(r.id, null);

    select i.paid_amount, i.payment_status
      into v_paid, v_status
      from public.invoices i
     where i.id = r.id;
    if not found then
      continue;
    end if;

    if v_paid is distinct from r.paid_amount
       or v_status is distinct from r.payment_status then
      v_changed := v_changed + 1;
      if v_changed <= v_max_print then
        raise notice 'CONVERGE changed % : paid % -> % | status % -> %',
          r.invoice_number, r.paid_amount, v_paid, r.payment_status, v_status;
      end if;
    end if;
  end loop;

  raise notice 'CONVERGE done: rows=% changed=% skipped_cancelled=% (printed at most %)',
    v_rows, v_changed, v_skipped, v_max_print;
end
$converge$;
