-- 20261229210000_has_role_3arg_and_posted_journal_tenant
--
-- أولويتين من قايمة الـ١٢: حاجتين موجودين على لايف وناقصين في البناء،
-- والاتنين بيكسروا حاجة فعلية مش نظرية.

-- ── ١. has_role(uuid, app_role, uuid) ───────────────────────────────────────
-- النسخة التلاتية مش موجودة في البناء. create_invite وrevoke_invite بينادوها
-- (وكمان activity_logs_retention_allowed) — يعني على أي بناء من الريبو إنشاء
-- دعوة أو إلغاؤها بيرمي «function does not exist». فيتشر مكسور.
-- التعريف من لايف بالحرف.
create or replace function public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = _user_id AND role = _role AND tenant_id = _tenant_id
  );
$function$;

-- ── ٢. _has_posted_journal: الحارس لازم يشوف الشركة ─────────────────────────
-- على لايف الدالة تلاتية بمعامل شركة افتراضي NULL:
--   tenant_id = COALESCE(_tenant_id, get_current_tenant())
-- في البناء نسخة بمعاملين بتقارن بـget_current_tenant() بس. يعني حارس
-- تعديل/حذف دفعة مرحّلة بيشوف الشركة الحالية مش شركة الصف — أضعف.
--
-- الـdrop لازم: لو سبنا الاتنين، أي نداء بمعاملين يبقى غامض (ambiguous)
-- والعشرة اللي بينادوها بمعاملين هيفشلوا. التلاتية بالـdefault بتخدم الاتنين.
drop function if exists public._has_posted_journal(text, uuid);

create or replace function public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid default null)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $function$
  SELECT EXISTS (
    SELECT 1 FROM public.journals
    WHERE source_type = _source_type
      AND source_id = _source_id
      AND tenant_id = COALESCE(_tenant_id, public.get_current_tenant())
      AND COALESCE(is_posted, false) = true
  );
$function$;

-- ونفس الدالة اللي بتستخدمها على لايف — بتمرق الشركة صريح
create or replace function public.prevent_posted_payment_mutation()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id) THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

-- ── ٣. صلاحيات سجل التدقيق ──────────────────────────────────────────────────
-- البناء بيمنح authenticated كتابة على سجل التدقيق. لايف: قراءة بس.
-- سجل بيقبل UPDATE أو DELETE مش سجل.
revoke insert, update, delete, truncate, trigger, references on public.audit_trail from authenticated, anon;
grant select on public.audit_trail to authenticated;

revoke update, delete, truncate, trigger, references on public.activity_logs from authenticated, anon;
grant select, insert on public.activity_logs to authenticated;

-- ── ٤. خمس قيود من الكتالوج الحيّ ──────────────────────────────────────────
do $do$
begin
  -- الاسم على لايف بالحرف: chart_of_accounts_code_key
  if not exists (select 1 from pg_constraint where conname='chart_of_accounts_code_key'
                   and conrelid='public.chart_of_accounts'::regclass) then
    alter table public.chart_of_accounts
      add constraint chart_of_accounts_code_key unique (tenant_id, code);
  end if;

  -- custom_roles_name_key: على لايف UNIQUE (name) — قيد بلا شركة.
  -- أسماء الأدوار الستة نفسها في كل شركة، فـUNIQUE(name) معناه إن الشركة
  -- التانية مستحيل تتجهز: أول دور هيتعارض مع دور الشركة الأولى. مقيس:
  -- provision_tenant بيرمي duplicate key. وعلى لايف الأدوار موجودة لشركة
  -- واحدة بس (٦ صفوف)، والتانية صفر — القيد عمره ما اتجرّب.
  -- ده مش عيب تثبيت، ده مانع للبيع. الصح UNIQUE (tenant_id, name).
  if not exists (select 1 from pg_constraint where conname='custom_roles_tenant_name_key'
                   and conrelid='public.custom_roles'::regclass) then
    alter table public.custom_roles
      add constraint custom_roles_tenant_name_key unique (tenant_id, name);
  end if;

  if not exists (select 1 from pg_constraint where conname='invoices_approval_source_check'
                   and conrelid='public.invoices'::regclass) then
    alter table public.invoices add constraint invoices_approval_source_check
      check (approval_source is null or approval_source = any (array['auto','manual']));
  end if;

  if not exists (select 1 from pg_constraint where conname='invoices_warehouse_id_fkey'
                   and conrelid='public.invoices'::regclass) then
    alter table public.invoices add constraint invoices_warehouse_id_fkey
      foreign key (warehouse_id) references public.warehouses(id) on delete restrict;
  end if;

  if not exists (select 1 from pg_constraint where conname='payments_amount_positive'
                   and conrelid='public.payments'::regclass) then
    alter table public.payments add constraint payments_amount_positive check (amount > 0);
  end if;
end
$do$;
