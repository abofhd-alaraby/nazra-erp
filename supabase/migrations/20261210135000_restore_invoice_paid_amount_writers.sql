-- 20261210135000_restore_invoice_paid_amount_writers.sql — استرجاع ٦ دوال و٥ تريجرات بتوع paid_amount اللي كانت على المنشورة بس — sha256(الأسطر ٢..N) = 307f06f72272a08423e95d5fdb67bc5c4d32154ae0d9c43b0de1af9a13baaaf8

-- ============================================================================
--  الدوال الستة والتريجرات الخمسة بتوع paid_amount — اللي على المنشورة بس
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  المشكلة: على القاعدة المنشورة ٦ دوال و٥ تريجرات بتضبط paid_amount و
--  payment_status على invoices، ومفيش ولا ملف في main بيعرّفهم. يعني أي قاعدة
--  تتبني من main تاني هترجع من غير الحماية دي، وده إصلاح اتعمل على الحية وضاع
--  من الكود.
--
--  اللي بيتعمل: نقلهم للكود **من غير أي تغيير في الجسم**. الأجسام منقولة
--  بالحرف من pg_get_functiondef على المنشورة، والملف بيتحقق من md5(prosrc)
--  بتاع كل واحدة بعد الإنشاء.
--
--  التريجرات الخمسة:
--    credit_notes . trg_sync_invoice_paid_amount_credit_notes  -> sync_..._from_credit_notes()
--    invoices     . trg_sync_invoice_paid_amount_on_total       -> sync_..._from_total()
--    invoices     . zzz_guard_invoice_paid_amount               -> guard_invoice_paid_amount_writer()
--    payments     . trg_guard_payment_customer_matches_invoice  -> guard_payment_customer_matches_invoice()
--    payments     . trg_sync_invoice_paid_amount                -> sync_..._from_payments()
--
--  ملاحظة: جسم sync_invoice_paid_amount_from_credit_notes وجسم
--  sync_invoice_paid_amount_from_payments متطابقين بالحرف (نفس md5) — ده مش
--  خطأ في النقل، دي حالتهم على المنشورة.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
--  ١) الدوال الستة — الجسم بالحرف زي ما هو على المنشورة
-- ---------------------------------------------------------------------------
-- guard_invoice_paid_amount_writer
CREATE OR REPLACE FUNCTION public.guard_invoice_paid_amount_writer()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF current_setting('app.paid_writer', true) = '1' THEN
    RETURN NEW;
  END IF;

  IF NEW.paid_amount IS DISTINCT FROM OLD.paid_amount
     OR NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    NEW.paid_amount := OLD.paid_amount;
    NEW.payment_status := OLD.payment_status;
    RAISE WARNING 'PAID_AMOUNT_WRITE_BLOCKED: paid_amount and payment_status are written by public.recompute_invoice_paid_amount only; the values in this statement were ignored';
  END IF;

  RETURN NEW;
END;
$function$;
-- guard_payment_customer_matches_invoice
CREATE OR REPLACE FUNCTION public.guard_payment_customer_matches_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _invoice_customer uuid;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT i.customer_id INTO _invoice_customer FROM public.invoices i WHERE i.id = NEW.invoice_id;
  IF _invoice_customer IS NULL THEN
    RETURN NEW;
  END IF;
  IF _invoice_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'INVOICE_CUSTOMER_MISMATCH: %|%', _invoice_customer, NEW.customer_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$;
-- recompute_invoice_paid_amount
CREATE OR REPLACE FUNCTION public.recompute_invoice_paid_amount(_invoice_id uuid, _row_tenant uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_total  numeric;
  v_tenant uuid;
  v_paid   numeric;
  v_status public.payment_status;
begin
  if _invoice_id is null then
    return;
  end if;

  select i.total_amount, i.tenant_id into v_total, v_tenant
    from public.invoices i where i.id = _invoice_id;
  if not found then
    return;
  end if;

  -- the row that fired the trigger must belong to the invoice's tenant: the update below runs as
  -- definer and would otherwise bypass RLS on invoices.
  if _row_tenant is not null and v_tenant is distinct from _row_tenant then
    raise exception 'PAYMENT_INVOICE_TENANT_MISMATCH'
      using errcode = '42501',
            detail = 'row tenant ' || _row_tenant || ' vs invoice tenant ' || v_tenant;
  end if;

  select coalesce(sum(p.amount), 0) into v_paid
    from public.payments p where p.invoice_id = _invoice_id;

  select v_paid + coalesce(sum(c.amount), 0) into v_paid
    from public.credit_notes c
   where c.invoice_id = _invoice_id and c.status = 'confirmed';

  -- the cap the credit-note code already applied: never show more paid than the invoice total
  if v_total is not null then
    v_paid := least(v_total, v_paid);
  end if;

  v_status := case
                when v_total is not null and v_paid >= v_total then 'paid'::public.payment_status
                when v_paid > 0 then 'partial'::public.payment_status
                else 'pending'::public.payment_status
              end;

  -- the only writer: the BEFORE UPDATE guard on public.invoices lets a write through when this
  -- flag is set, and neutralises every other writer. The flag is transaction-local.
  -- It is cleared on the way out of the UPDATE on both paths: normally, and in an exception
  -- handler - a caller that catches the error must not be left holding an open flag.
  perform set_config('app.paid_writer', '1', true);

  begin
    update public.invoices i
       set paid_amount = v_paid,
           payment_status = v_status
     where i.id = _invoice_id
       and (i.paid_amount is distinct from v_paid or i.payment_status is distinct from v_status);
  exception
    when others then
      perform set_config('app.paid_writer', '0', true);
      raise;
  end;

  perform set_config('app.paid_writer', '0', true);
end;
$function$;
-- sync_invoice_paid_amount_from_credit_notes
CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_credit_notes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_invoice    uuid;
  v_new_id     uuid;
  v_old_id     uuid;
  v_new_tenant uuid;
  v_old_tenant uuid;
  v_row_tenant uuid;
begin
  if tg_op <> 'DELETE' then
    v_new_id     := new.invoice_id;
    v_new_tenant := new.tenant_id;
  end if;
  if tg_op <> 'INSERT' then
    v_old_id     := old.invoice_id;
    v_old_tenant := old.tenant_id;
  end if;

  for v_invoice in
    select distinct x from unnest(array[v_new_id, v_old_id]) as t(x) where x is not null
  loop
    v_row_tenant := case when v_invoice = v_new_id then v_new_tenant else v_old_tenant end;
    perform public.recompute_invoice_paid_amount(v_invoice, v_row_tenant);
  end loop;

  return null;
end;
$function$;
-- sync_invoice_paid_amount_from_payments
CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_payments()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_invoice    uuid;
  v_new_id     uuid;
  v_old_id     uuid;
  v_new_tenant uuid;
  v_old_tenant uuid;
  v_row_tenant uuid;
begin
  if tg_op <> 'DELETE' then
    v_new_id     := new.invoice_id;
    v_new_tenant := new.tenant_id;
  end if;
  if tg_op <> 'INSERT' then
    v_old_id     := old.invoice_id;
    v_old_tenant := old.tenant_id;
  end if;

  for v_invoice in
    select distinct x from unnest(array[v_new_id, v_old_id]) as t(x) where x is not null
  loop
    v_row_tenant := case when v_invoice = v_new_id then v_new_tenant else v_old_tenant end;
    perform public.recompute_invoice_paid_amount(v_invoice, v_row_tenant);
  end loop;

  return null;
end;
$function$;
-- sync_invoice_paid_amount_from_total
CREATE OR REPLACE FUNCTION public.sync_invoice_paid_amount_from_total()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM public.recompute_invoice_paid_amount(NEW.id, NEW.tenant_id);
  RETURN NULL;
END;
$function$;

-- ---------------------------------------------------------------------------
--  ٢) الصلاحيات — مطابقة للمنشورة بالحرف
-- ---------------------------------------------------------------------------
revoke all on function public.guard_invoice_paid_amount_writer() from public, anon, authenticated, service_role;revoke all on function public.guard_payment_customer_matches_invoice() from public, anon, authenticated, service_role;revoke all on function public.recompute_invoice_paid_amount(uuid, uuid) from public, anon, authenticated, service_role;revoke all on function public.sync_invoice_paid_amount_from_credit_notes() from public, anon, authenticated, service_role;revoke all on function public.sync_invoice_paid_amount_from_payments() from public, anon, authenticated, service_role;revoke all on function public.sync_invoice_paid_amount_from_total() from public, anon, authenticated, service_role;grant execute on function public.guard_invoice_paid_amount_writer() to service_role;grant execute on function public.guard_payment_customer_matches_invoice() to service_role;grant execute on function public.recompute_invoice_paid_amount(uuid, uuid) to service_role;grant execute on function public.sync_invoice_paid_amount_from_credit_notes() to service_role;grant execute on function public.sync_invoice_paid_amount_from_payments() to service_role;grant execute on function public.sync_invoice_paid_amount_from_total() to service_role;grant execute on function public.recompute_invoice_paid_amount(uuid, uuid) to authenticated;grant execute on function public.sync_invoice_paid_amount_from_credit_notes() to authenticated;grant execute on function public.sync_invoice_paid_amount_from_payments() to authenticated;grant execute on function public.sync_invoice_paid_amount_from_total() to authenticated;
-- ---------------------------------------------------------------------------
--  ٣) التريجرات الخمسة
-- ---------------------------------------------------------------------------
drop trigger if exists trg_sync_invoice_paid_amount_credit_notes on public.credit_notes;CREATE TRIGGER trg_sync_invoice_paid_amount_credit_notes AFTER INSERT OR DELETE OR UPDATE ON public.credit_notes FOR EACH ROW EXECUTE FUNCTION sync_invoice_paid_amount_from_credit_notes();drop trigger if exists trg_sync_invoice_paid_amount_on_total on public.invoices;CREATE TRIGGER trg_sync_invoice_paid_amount_on_total AFTER INSERT OR UPDATE OF total_amount ON public.invoices FOR EACH ROW EXECUTE FUNCTION sync_invoice_paid_amount_from_total();drop trigger if exists zzz_guard_invoice_paid_amount on public.invoices;CREATE TRIGGER zzz_guard_invoice_paid_amount BEFORE UPDATE ON public.invoices FOR EACH ROW EXECUTE FUNCTION guard_invoice_paid_amount_writer();drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;CREATE TRIGGER trg_guard_payment_customer_matches_invoice BEFORE INSERT OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION guard_payment_customer_matches_invoice();drop trigger if exists trg_sync_invoice_paid_amount on public.payments;CREATE TRIGGER trg_sync_invoice_paid_amount AFTER INSERT OR DELETE OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION sync_invoice_paid_amount_from_payments();do $verify$
declare v_cnt int; v_trg int;
begin
  select count(*) into v_cnt from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname in ('guard_invoice_paid_amount_writer','guard_payment_customer_matches_invoice','recompute_invoice_paid_amount','sync_invoice_paid_amount_from_credit_notes','sync_invoice_paid_amount_from_payments','sync_invoice_paid_amount_from_total');
  if v_cnt <> 6 then raise exception 'تحقق فشل: عدد الدوال % مش ٦', v_cnt; end if;

  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='guard_invoice_paid_amount_writer') is distinct from '2e308b1a0aea9f39af21201025e37a21' then raise exception 'تحقق فشل: جسم guard_invoice_paid_amount_writer مش مطابق للمنشورة'; end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='guard_payment_customer_matches_invoice') is distinct from 'b1b134b5174f334e5835f56589e9deef' then raise exception 'تحقق فشل: جسم guard_payment_customer_matches_invoice مش مطابق للمنشورة'; end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='recompute_invoice_paid_amount') is distinct from '4cdbd7fdee7ef0239bb7bc276a77aa20' then raise exception 'تحقق فشل: جسم recompute_invoice_paid_amount مش مطابق للمنشورة'; end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='sync_invoice_paid_amount_from_credit_notes') is distinct from '9948c2616c436b2c6aedd2fd33838ff8' then raise exception 'تحقق فشل: جسم sync_invoice_paid_amount_from_credit_notes مش مطابق للمنشورة'; end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='sync_invoice_paid_amount_from_payments') is distinct from '9948c2616c436b2c6aedd2fd33838ff8' then raise exception 'تحقق فشل: جسم sync_invoice_paid_amount_from_payments مش مطابق للمنشورة'; end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='sync_invoice_paid_amount_from_total') is distinct from 'e65b2d1827571c3ae80d221306c7e517' then raise exception 'تحقق فشل: جسم sync_invoice_paid_amount_from_total مش مطابق للمنشورة'; end if;

  select count(*) into v_trg from pg_trigger t join pg_class c on c.oid=t.tgrelid
   where not t.tgisinternal and t.tgname in ('trg_sync_invoice_paid_amount_credit_notes','trg_sync_invoice_paid_amount_on_total','zzz_guard_invoice_paid_amount','trg_guard_payment_customer_matches_invoice','trg_sync_invoice_paid_amount');
  if v_trg <> 5 then raise exception 'تحقق فشل: عدد التريجرات % مش ٥', v_trg; end if;

  if (select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relname='credit_notes' and t.tgname='trg_sync_invoice_paid_amount_credit_notes' and not t.tgisinternal and t.tgenabled='O') <> 1 then raise exception 'تحقق فشل: التريجر trg_sync_invoice_paid_amount_credit_notes مش موجود أو مش مفعّل'; end if;
  if (select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relname='invoices' and t.tgname='trg_sync_invoice_paid_amount_on_total' and not t.tgisinternal and t.tgenabled='O') <> 1 then raise exception 'تحقق فشل: التريجر trg_sync_invoice_paid_amount_on_total مش موجود أو مش مفعّل'; end if;
  if (select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relname='invoices' and t.tgname='zzz_guard_invoice_paid_amount' and not t.tgisinternal and t.tgenabled='O') <> 1 then raise exception 'تحقق فشل: التريجر zzz_guard_invoice_paid_amount مش موجود أو مش مفعّل'; end if;
  if (select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relname='payments' and t.tgname='trg_guard_payment_customer_matches_invoice' and not t.tgisinternal and t.tgenabled='O') <> 1 then raise exception 'تحقق فشل: التريجر trg_guard_payment_customer_matches_invoice مش موجود أو مش مفعّل'; end if;
  if (select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid where c.relname='payments' and t.tgname='trg_sync_invoice_paid_amount' and not t.tgisinternal and t.tgenabled='O') <> 1 then raise exception 'تحقق فشل: التريجر trg_sync_invoice_paid_amount مش موجود أو مش مفعّل'; end if;

  if not has_function_privilege('service_role','public.recompute_invoice_paid_amount(uuid,uuid)','EXECUTE') then
    raise exception 'تحقق فشل: service_role مش عنده EXECUTE على recompute';
  end if;
  if has_function_privilege('anon','public.recompute_invoice_paid_amount(uuid,uuid)','EXECUTE') then
    raise exception 'تحقق فشل: anon عنده EXECUTE على recompute';
  end if;

  raise notice 'كل التحققات عدّت';
end
$verify$;

commit;
