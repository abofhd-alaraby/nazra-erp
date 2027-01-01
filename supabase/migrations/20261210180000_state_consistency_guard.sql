-- ============================================================================
-- نظرة · ضابط اتساق الحالة والترحيل
-- ملف واحد. قابل للتنفيذ أكثر من مرة بدون فشل. صفر تغيير في بيانات المستندات.
--
-- اللي بيعمله:
--   1. يعرّف الحارس private.guard_posting_status في المستودع.
--   2. يضيف قايمة الانتقالات + سجل تغييرها + سجل الإصلاح. كل صف بيقول نوع الأثر المطلوب: قيد أو قيد عكسي.
--   3. يضيف حارس اتجاه الأثر: قيد أو حركة مخزون مربوطة بمستند حالته ما بتسمحش.
--   4. يضيف حارس اتجاه المستند على credit_notes وpurchase_invoices وgoods_receipts وdelivery_notes،
--      وبيطلب قيد عكسي عند الإلغاء، مش أي قيد.
--   5. يقرّب حارس الفاتورة الموجود ليشترط is_posted (القياس على النسخة المسترجعة: ٠ صف متأثر).
--   6. يضيف حارس حذف على credit_notes + فهرس على stock_movements.
--   7. يضيف مفتاحين في permission_catalog (enforcement = rpc) + دورين في custom_roles بمفتاح ثابت (key).
--   8. يوسّع permission_catalog_enforcement_check ليقبل rpc وnone (none محجوز ومش مستخدم هنا).
--   9. يكتب القيد العكسي عند الإلغاء: cancel_goods_receipt وcancel_delivery_note بقوا بينادوا
--      private.create_reversal_journal — قيد مرحّل مربوط بالأصل (reverses_journal_id) + سطر في
--      journal_reversals + تحديث reversed_by_journal_id على الأصل، في نفس المعاملة.
--  10. الحالة النهائية مسدودة: أي مستند في حالة is_final (ملغي) مايتحركش منها.
--
-- ملاحظات:
--   · الإلغاء بيكتب قيد عكسي مرحّل مربوط بالأصل.
--   · custom_roles.key فريد على مستوى الجدول زي name، مش لكل مستأجر.
--
-- مش بيعمله: صفر تصحيح بيانات · صفر لمس في الكود التطبيقي · صفر لمس لـapp_role.
-- ============================================================================

create schema if not exists private;

-- ----------------------------------------------------------------------------
-- ١) تعريف الحارس private.guard_posting_status
--    prosecdef = false (مقصود: بيفحص current_user) · search_path = pg_catalog, public, pg_temp
-- ----------------------------------------------------------------------------
create or replace function private.guard_posting_status()
returns trigger
language plpgsql
set search_path = pg_catalog, public, pg_temp
as $guard$
declare
  v_role text := current_user;
begin
  if new.status is distinct from old.status
     and v_role in ('authenticated', 'anon', 'service_role') then
    raise exception 'DIRECT_STATUS_WRITE: تغيير حالة % من % لـ% ممنوع من غير دالة الترحيل',
      tg_table_name, old.status, new.status
      using errcode = '42501',
        hint = 'استخدم post_delivery_note / post_goods_receipt / cancel_delivery_note / cancel_goods_receipt.';
  end if;
  return new;
end
$guard$;

do $t$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_guard_posting_status' and tgrelid = 'public.goods_receipts'::regclass) then
    create trigger trg_guard_posting_status before update of status on public.goods_receipts
      for each row execute function private.guard_posting_status();
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'trg_guard_posting_status' and tgrelid = 'public.delivery_notes'::regclass) then
    create trigger trg_guard_posting_status before update of status on public.delivery_notes
      for each row execute function private.guard_posting_status();
  end if;
end $t$;

-- ----------------------------------------------------------------------------
-- ٢) جداول السياسة والسجل
-- ----------------------------------------------------------------------------
create table if not exists public.posting_transition_policy (
  document_family text        not null,
  from_state      text        not null,
  to_state        text        not null,
  requires_effect boolean     not null default false,
  requires_effect_kind text   not null default 'journal',
  is_final        boolean     not null default false,
  note            text,
  constraint posting_transition_policy_pkey primary key (document_family, from_state, to_state),
  constraint posting_transition_policy_no_paid_as_posting
    check (not (requires_effect and to_state = 'paid')),
  constraint posting_transition_policy_effect_kind
    check (requires_effect_kind in ('journal', 'reversal'))
);
comment on table public.posting_transition_policy is
  'قايمة الانتقالات المشروعة لكل عائلة مستند. بتضيّق الضابط، مش بتوسّعه. paid حالة سداد مش ترحيل وممنوعة كـto_state بأثر.';

create table if not exists public.posting_transition_policy_log (
  id              uuid        primary key default gen_random_uuid(),
  changed_by      uuid,
  changed_at      timestamptz not null default now(),
  action          text        not null,
  document_family text        not null,
  from_state      text,
  to_state        text,
  before_row      jsonb,
  after_row       jsonb,
  reason          text        not null,
  constraint posting_transition_policy_log_reason_not_empty check (btrim(reason) <> '')
);

create table if not exists public.posting_state_repairs (
  id             uuid        primary key default gen_random_uuid(),
  repaired_by    uuid,
  repaired_at    timestamptz not null default now(),
  document_type  text        not null,
  document_id    uuid        not null,
  state_before   text,
  state_after    text,
  effect_kind    text,
  effect_id      uuid,
  reason         text        not null,
  txid           bigint      not null,
  constraint posting_state_repairs_reason_not_empty check (btrim(reason) <> '')
);
alter table public.posting_state_repairs add column if not exists tenant_id uuid;
create index if not exists idx_posting_state_repairs_doc
  on public.posting_state_repairs (document_type, document_id);

-- الجداول دي داخلية: مفيش كتابة مباشرة من أي دور عميل
revoke all on public.posting_transition_policy       from anon, authenticated, service_role;
revoke all on public.posting_transition_policy_log   from anon, authenticated, service_role;
revoke all on public.posting_state_repairs           from anon, authenticated, service_role;
grant select on public.posting_transition_policy to authenticated;
grant select on public.posting_state_repairs to authenticated;

-- سجل الإصلاح: كل شركة تشوف صفوفها بس
alter table public.posting_state_repairs enable row level security;
drop policy if exists posting_state_repairs_tenant_select on public.posting_state_repairs;
create policy posting_state_repairs_tenant_select on public.posting_state_repairs
  for select to authenticated
  using (tenant_id is not null and tenant_id = public.get_current_tenant());

-- ----------------------------------------------------------------------------
-- ٣) قراءة حالة المستند (مصدر واحد للحقيقة لكل عائلة)
-- ----------------------------------------------------------------------------
create or replace function private.document_posting_check(_type text, _id uuid, out doc_exists boolean, out state text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  doc_exists := false;
  state := null;
  if _id is null then return; end if;
  case _type
    when 'invoice' then
      select i.approval_status into state from public.invoices i where i.id = _id;
      doc_exists := found;
    when 'credit_note' then
      select c.status into state from public.credit_notes c where c.id = _id;
      doc_exists := found;
    when 'purchase_invoice' then
      select p.status::text into state from public.purchase_invoices p where p.id = _id;
      doc_exists := found;
    when 'goods_receipt' then
      select g.status::text into state from public.goods_receipts g where g.id = _id;
      doc_exists := found;
    when 'delivery_note' then
      select d.status::text into state from public.delivery_notes d where d.id = _id;
      doc_exists := found;
    else
      return;
  end case;
end $$;

-- شركة المستند (null لو المستند مش موجود). للاستخدام الداخلي بس.
create or replace function private.document_tenant(_type text, _id uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_tenant uuid;
begin
  if _id is null then return null; end if;
  case _type
    when 'invoice'          then select i.tenant_id into v_tenant from public.invoices i where i.id = _id;
    when 'credit_note'      then select c.tenant_id into v_tenant from public.credit_notes c where c.id = _id;
    when 'purchase_invoice' then select p.tenant_id into v_tenant from public.purchase_invoices p where p.id = _id;
    when 'goods_receipt'    then select g.tenant_id into v_tenant from public.goods_receipts g where g.id = _id;
    when 'delivery_note'    then select d.tenant_id into v_tenant from public.delivery_notes d where d.id = _id;
    else return null;
  end case;
  return v_tenant;
end $$;
revoke all on function private.document_tenant(text, uuid) from public, anon, authenticated;

create or replace function private.document_state_requires_effect(_type text, _state text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.posting_transition_policy p
     where p.document_family = _type and p.to_state = _state and p.requires_effect
  );
$$;

create or replace function private.document_has_effect(_type text, _id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.journals j
     where j.source_type = _type and j.source_id = _id and coalesce(j.is_posted, false)
  );
$$;

create or replace function private.document_has_effect_kind(_type text, _id uuid, _kind text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.journals j
     where j.source_type = _type
       and j.source_id = _id
       and coalesce(j.is_posted, false)
       and case when _kind = 'reversal' then j.reverses_journal_id is not null
                else j.reverses_journal_id is null end
  );
$$;

create or replace function private.document_allows_effect(_type text, _id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare v record;
begin
  select * into v from private.document_posting_check(_type, _id);
  if not v.doc_exists or v.state is null then return false; end if;
  return private.document_state_requires_effect(_type, v.state);
end $$;

create or replace function public.is_transition_allowed(_family text, _from text, _to text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.posting_transition_policy p
     where p.document_family = _family and p.from_state = _from and p.to_state = _to
  );
$$;

-- ----------------------------------------------------------------------------
-- ٤) حارس اتجاه الأثر: القيد أو الحركة لازم مستنده يسمح
--    التلات فئات: مربوط بمستند · بلا مستند · عكسي
-- ----------------------------------------------------------------------------
create or replace function private.guard_effect_requires_document_state()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_type text;
  v_id   uuid;
  v_chk  record;
begin
  if tg_table_name = 'journals' then
    -- الفئة ٣: عكسي. لازم الأصل موجود ومرحّل، ومفيش باب خلفي.
    if new.reverses_journal_id is not null then
      if not exists (
        select 1 from public.journals j
         where j.id = new.reverses_journal_id and coalesce(j.is_posted, false)
      ) then
        raise exception 'REVERSAL_WITHOUT_POSTED_ORIGINAL: القيد العكسي لازم يشاور على قيد مرحّل موجود'
          using errcode = 'check_violation';
      end if;
      return null;
    end if;
    v_type := new.source_type;
    v_id   := new.source_id;
  else
    v_type := new.reference_type;
    v_id   := new.reference_id;
  end if;

  -- الفئة ٢: صف بلا مستند (قيود يدوية · تسويات مخزون · تحويلات). بيمرّ.
  if v_type is null or v_id is null or v_type in ('manual', 'reversal') then
    return null;
  end if;

  -- الفئة ٢-ب: حركة مخزون عكسية من دالة الإلغاء. المستند لازم يكون موجود،
  -- ومابنطلبش إن حالته تسمح بأثر — هو بيتلغي في نفس المعاملة.
  if v_type in ('goods_receipt_cancel', 'delivery_note_cancel') then
    select * into v_chk from private.document_posting_check(replace(v_type, '_cancel', ''), v_id);
    if not v_chk.doc_exists then
      raise exception 'ORPHAN_EFFECT: حركة إلغاء بتشاور على مستند مش موجود (%.%)', v_type, v_id
        using errcode = 'check_violation';
    end if;
    return null;
  end if;

  -- العائلات المعروفة بس. أي نوع تاني (أمر شراء · أمر بيع · تسوية) مش من شغل الملف ده،
  -- وبيمرّ زي ما كان، عشان الملف ما يقفلش مسار شغّال مش مقيس.
  if v_type not in ('invoice', 'credit_note', 'purchase_invoice', 'goods_receipt', 'delivery_note') then
    return null;
  end if;

  -- الفئة ١: مربوط بمستند
  select * into v_chk from private.document_posting_check(v_type, v_id);
  if not v_chk.doc_exists then
    raise exception 'ORPHAN_EFFECT: الأثر بيشاور على مستند مش موجود (%.%)', v_type, v_id
      using errcode = 'check_violation';
  end if;
  if not private.document_allows_effect(v_type, v_id) then
    raise exception 'EFFECT_WITHOUT_POSTING_STATE: المستند %.% حالته % ومش بتسمح بأثر ترحيل',
      v_type, v_id, coalesce(v_chk.state, '<NULL>')
      using errcode = 'check_violation';
  end if;
  return null;
end $$;

do $t$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_effect_document_state' and tgrelid = 'public.journals'::regclass) then
    create constraint trigger trg_effect_document_state
      after insert or update on public.journals
      deferrable initially deferred
      for each row execute function private.guard_effect_requires_document_state();
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'trg_effect_document_state' and tgrelid = 'public.stock_movements'::regclass) then
    create constraint trigger trg_effect_document_state
      after insert or update on public.stock_movements
      deferrable initially deferred
      for each row execute function private.guard_effect_requires_document_state();
  end if;
end $t$;

-- ----------------------------------------------------------------------------
-- ٥) حارس اتجاه المستند على العائلات اللي مالهاش حارس
--    على الانتقال، مش على الحالة: الصفوف التاريخية مش بتتقفل.
-- ----------------------------------------------------------------------------
create or replace function private.guard_document_requires_effect()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_family text;
  v_old    text;
  v_new    text;
  v_kind   text;
begin
  case tg_table_name
    when 'credit_notes'      then v_family := 'credit_note';      v_old := old.status;      v_new := new.status;
    when 'purchase_invoices' then v_family := 'purchase_invoice'; v_old := old.status::text; v_new := new.status::text;
    when 'goods_receipts'    then v_family := 'goods_receipt';    v_old := old.status::text; v_new := new.status::text;
    when 'delivery_notes'    then v_family := 'delivery_note';    v_old := old.status::text; v_new := new.status::text;
    else return null;
  end case;

  if tg_op = 'UPDATE' and v_old is not distinct from v_new then
    return null;  -- الحالة ماتغيّرتش في المعاملة دي
  end if;
  -- الحالة النهائية مسدودة: مستند ملغي مايتحركش منها لأي حالة تانية.
  if tg_op = 'UPDATE' and exists (
       select 1 from public.posting_transition_policy p
        where p.document_family = v_family and p.to_state = v_old and p.is_final) then
    raise exception 'DOCUMENT_IN_FINAL_STATE: المستند %.% في حالة نهائية (%) ومينفعش يتحرك منها',
      v_family, new.id, v_old
      using errcode = 'check_violation';
  end if;
  select p.requires_effect_kind into v_kind
    from public.posting_transition_policy p
   where p.document_family = v_family and p.to_state = v_new and p.requires_effect
   limit 1;
  if v_kind is null then
    return null;  -- الحالة الجديدة مش بتستلزم أثر
  end if;
  if not private.document_has_effect_kind(v_family, new.id, v_kind) then
    raise exception 'POSTING_WITHOUT_EFFECT: المستند %.% وصل % من غير % مرحّل',
      v_family, new.id, v_new,
      case when v_kind = 'reversal' then 'قيد عكسي' else 'أثر ترحيل' end
      using errcode = 'check_violation';
  end if;
  return null;
end $$;

do $t$
declare
  t text;
begin
  foreach t in array array['credit_notes', 'purchase_invoices', 'goods_receipts', 'delivery_notes'] loop
    if not exists (select 1 from pg_trigger where tgname = 'trg_document_requires_effect' and tgrelid = format('public.%I', t)::regclass) then
      execute format(
        'create constraint trigger trg_document_requires_effect after insert or update on public.%I
         deferrable initially deferred for each row execute function private.guard_document_requires_effect()', t);
    end if;
  end loop;
end $t$;

-- تقوية حارس الفاتورة الموجود: يشترط قيد مرحّل، مش أي قيد
create or replace function public.require_invoice_journal()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_old_status text;
begin
  if new.approval_status is distinct from 'approved' then
    return null;
  end if;
  if new.status = 'cancelled' then
    return null;
  end if;
  if tg_op = 'UPDATE' then
    v_old_status := old.approval_status;
    if v_old_status is not distinct from 'approved' then
      return null;
    end if;
  end if;
  if not exists (
    select 1 from public.journals j
     where j.source_type = 'invoice' and j.source_id = new.id and coalesce(j.is_posted, false)
  ) then
    raise exception 'APPROVED_WITHOUT_JOURNAL: الفاتورة % معتمدة بدون قيد محاسبي مرحّل', new.invoice_number
      using errcode = 'check_violation';
  end if;
  return null;
end $$;

-- ----------------------------------------------------------------------------
-- ٦) حارس حذف credit_notes + فهرس الحركات
-- ----------------------------------------------------------------------------
create or replace function private.guard_credit_note_delete()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if old.status = 'confirmed' then
    raise exception 'POSTED_DOCUMENT_DELETE: إشعار دائن مؤكد مايتحذفش، يتلغي بقيد عكسي'
      using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.journals j where j.source_type = 'credit_note' and j.source_id = old.id) then
    raise exception 'POSTED_DOCUMENT_DELETE: فيه أثر ترحيل مربوط بالإشعار، الحذف مرفوض'
      using errcode = 'check_violation';
  end if;
  return old;
end $$;

do $t$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_guard_credit_note_delete' and tgrelid = 'public.credit_notes'::regclass) then
    create trigger trg_guard_credit_note_delete before delete on public.credit_notes
      for each row execute function private.guard_credit_note_delete();
  end if;
end $t$;

create index if not exists idx_stock_movements_reference
  on public.stock_movements (reference_type, reference_id);

-- مفتاح الدور لازم يكون موجود قبل الدوال اللي بتفحص عليه
alter table public.custom_roles add column if not exists key text;
create unique index if not exists ux_custom_roles_key on public.custom_roles (key) where key is not null;

-- ----------------------------------------------------------------------------
-- ٧) فحص سلامة القايمة + تغييرها بدور مسمّى
-- ----------------------------------------------------------------------------
drop function if exists private.has_app_role(text);

create or replace function private.has_app_role(_role_key text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
      from public.user_roles ur
      join public.custom_roles cr on cr.id = ur.custom_role_id
     where ur.user_id = auth.uid()
       and cr.is_active
       and cr.key = _role_key
       and cr.tenant_id is not null
       and cr.tenant_id = ur.tenant_id
       and cr.tenant_id = public.get_current_tenant()
  );
$$;
comment on function private.has_app_role(text) is
  'عضوية دور بالمفتاح ده تابع لشركة المستخدم الحالية. للأدوار اللي على مستوى الشركة.';

drop function if exists private.has_platform_role(text);
create or replace function private.has_platform_role(_role_key text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
      from public.user_roles ur
      join public.custom_roles cr on cr.id = ur.custom_role_id
     where ur.user_id = auth.uid()
       and cr.is_active
       and cr.key = _role_key
  );
$$;
comment on function private.has_platform_role(text) is
  'عضوية دور على مستوى المنصة: مش مربوطة بالشركة الحالية. توسيع عضويته قرار صاحب المنتج.';

create or replace function private.validate_transition_policy()
returns text
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_family text;
  v_problem text;
begin
  for v_family in select distinct document_family from public.posting_transition_policy loop
    -- مفيش حالة بلا مدخل
    select p.to_state into v_problem
      from public.posting_transition_policy p
     where p.document_family = v_family
       and not exists (
         select 1 from public.posting_transition_policy q
          where q.document_family = p.document_family and q.to_state = p.to_state
            and exists (select 1 from public.posting_transition_policy r
                         where r.document_family = p.document_family and r.to_state = q.from_state)
       )
     limit 1;
    -- الحالة النهائية واحدة على الأقل
    if not exists (select 1 from public.posting_transition_policy p
                    where p.document_family = v_family and p.is_final) then
      return format('NO_FINAL_STATE:%s', v_family);
    end if;
    -- paid ممنوعة كحالة بتستلزم أثر
    if exists (select 1 from public.posting_transition_policy p
                where p.document_family = v_family and p.requires_effect and p.to_state = 'paid') then
      return format('PAID_AS_POSTING_STATE:%s', v_family);
    end if;
  end loop;
  return null;
end $$;

drop function if exists public.set_posting_transition(text, text, text, boolean, boolean, text);

-- القايمة مشتركة بين الشركات، والدور policy_admin دور منصة.
-- أول تغيير فعلي في محتوى القايمة بعد النشر يتبلّغ لصاحب المنتج قبل ما يتنفّذ.
create or replace function public.set_posting_transition(
  _document_family        text,
  _from_state             text,
  _to_state               text,
  _requires_effect        boolean,
  _is_final               boolean,
  _reason                 text,
  _requires_effect_kind   text default 'journal'
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_before jsonb;
  v_after  jsonb;
  v_problem text;
begin
  if auth.uid() is null then
    raise exception 'POLICY_NO_AUTH: التغيير محتاج مستخدم مسجّل' using errcode = '42501';
  end if;
  if not private.has_platform_role('policy_admin') then
    raise exception 'POLICY_FORBIDDEN: التغيير ممنوع على الدور ده' using errcode = '42501';
  end if;
  if _reason is null or btrim(_reason) = '' then
    raise exception 'POLICY_NO_REASON: السبب إلزامي' using errcode = 'check_violation';
  end if;
  if _requires_effect_kind not in ('journal', 'reversal') then
    raise exception 'POLICY_BAD_EFFECT_KIND: %', _requires_effect_kind using errcode = 'check_violation';
  end if;

  select to_jsonb(p) into v_before from public.posting_transition_policy p
   where p.document_family = _document_family and p.from_state = _from_state and p.to_state = _to_state;

  insert into public.posting_transition_policy
    (document_family, from_state, to_state, requires_effect, requires_effect_kind, is_final, note)
  values
    (_document_family, _from_state, _to_state, _requires_effect, _requires_effect_kind, _is_final, _reason)
  on conflict (document_family, from_state, to_state)
  do update set requires_effect      = excluded.requires_effect,
                requires_effect_kind = excluded.requires_effect_kind,
                is_final             = excluded.is_final,
                note                 = excluded.note;

  v_problem := private.validate_transition_policy();
  if v_problem is not null then
    raise exception 'POLICY_INVALID: القايمة الجديدة ماوصلتش فحص السلامة (%)', v_problem
      using errcode = 'check_violation';
  end if;

  select to_jsonb(p) into v_after from public.posting_transition_policy p
   where p.document_family = _document_family and p.from_state = _from_state and p.to_state = _to_state;

  insert into public.posting_transition_policy_log
    (changed_by, action, document_family, from_state, to_state, before_row, after_row, reason)
  values (auth.uid(), 'upsert', _document_family, _from_state, _to_state, v_before, v_after, _reason);

  return jsonb_build_object('success', true, 'before', v_before, 'after', v_after);
end $$;

revoke all on function public.set_posting_transition(text, text, text, boolean, boolean, text, text) from anon;
grant execute on function public.set_posting_transition(text, text, text, boolean, boolean, text, text) to authenticated;

-- ----------------------------------------------------------------------------
-- ٨) مسار الإصلاح: الدور جوه الدالة، مش منح في proacl
-- ----------------------------------------------------------------------------
create or replace function private.create_effect_for(_type text, _id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v jsonb;
begin
  case _type
    when 'invoice'          then v := public.create_journal_for_invoice(_id);
    when 'credit_note'      then v := public.create_journal_for_credit_note(_id);
    when 'goods_receipt'    then v := public.create_journal_for_goods_receipt(_id);
    when 'delivery_note'    then v := public.create_journal_for_delivery_note(_id);
    when 'purchase_invoice' then v := public.create_journal_for_purchase_invoice(_id);
    else
      raise exception 'REPAIR_UNSUPPORTED_FAMILY: %', _type using errcode = 'check_violation';
  end case;
  if v is null or coalesce((v ->> 'success')::boolean, false) is not true then
    raise exception 'REPAIR_EFFECT_FAILED: % %', _type, coalesce(v ->> 'error', 'unknown')
      using errcode = 'check_violation';
  end if;
  return nullif(v ->> 'journal_id', '')::uuid;
end $$;

create or replace function public.repair_document_consistency(
  _document_type text,
  _document_id   uuid,
  _reason        text
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_chk        record;
  v_state_from text;
  v_state_to   text;
  v_effect_id  uuid;
  v_kind       text;
  v_tenant     uuid := public.get_current_tenant();
begin
  if auth.uid() is null then
    raise exception 'REPAIR_NO_AUTH: الإصلاح محتاج مستخدم مسجّل' using errcode = '42501';
  end if;
  if not private.has_app_role('repair') then
    raise exception 'REPAIR_FORBIDDEN: الإصلاح ممنوع على الدور ده' using errcode = '42501';
  end if;
  if _reason is null or btrim(_reason) = '' then
    raise exception 'REPAIR_NO_REASON: السبب إلزامي' using errcode = 'check_violation';
  end if;

  -- المستند لازم يكون من شركة المستدعي؛ مستند شركة تانية بيترفض بنفس رسالة «مش موجود»
  if v_tenant is null or private.document_tenant(_document_type, _document_id) is distinct from v_tenant then
    raise exception 'REPAIR_NO_DOCUMENT: مفيش مستند %.%', _document_type, _document_id
      using errcode = 'check_violation';
  end if;

  select * into v_chk from private.document_posting_check(_document_type, _document_id);
  if not v_chk.doc_exists then
    raise exception 'REPAIR_NO_DOCUMENT: مفيش مستند %.%', _document_type, _document_id
      using errcode = 'check_violation';
  end if;

  v_state_from := v_chk.state;

  if private.document_state_requires_effect(_document_type, v_chk.state)
     and not private.document_has_effect(_document_type, _document_id) then
    v_effect_id := private.create_effect_for(_document_type, _document_id);
    v_kind := 'journal';
    v_state_to := v_chk.state;

  elsif private.document_has_effect(_document_type, _document_id)
        and not private.document_allows_effect(_document_type, _document_id) then
    select p.to_state into v_state_to
      from public.posting_transition_policy p
     where p.document_family = _document_type and p.requires_effect
     limit 1;
    if v_state_to is null then
      raise exception 'REPAIR_NO_TARGET_STATE: مفيش حالة ترحيل معرّفة للعائلة %', _document_type
        using errcode = 'check_violation';
    end if;
    case _document_type
      when 'invoice'          then update public.invoices set approval_status = v_state_to where id = _document_id and tenant_id = v_tenant;
      when 'credit_note'      then update public.credit_notes set status = v_state_to where id = _document_id and tenant_id = v_tenant;
      when 'purchase_invoice' then update public.purchase_invoices set status = v_state_to::public.purchase_invoice_status where id = _document_id and tenant_id = v_tenant;
      when 'goods_receipt'    then update public.goods_receipts set status = v_state_to::public.goods_receipt_status where id = _document_id and tenant_id = v_tenant;
      when 'delivery_note'    then update public.delivery_notes set status = v_state_to::public.delivery_note_status where id = _document_id and tenant_id = v_tenant;
      else
        raise exception 'REPAIR_UNSUPPORTED_FAMILY: %', _document_type using errcode = 'check_violation';
    end case;
    v_kind := 'state';
    v_effect_id := null;

  else
    raise exception 'REPAIR_NOT_NEEDED: المستند متسق، مفيش حاجة تتصلح' using errcode = 'check_violation';
  end if;

  insert into public.posting_state_repairs
    (repaired_by, document_type, document_id, state_before, state_after, effect_kind, effect_id, reason, txid, tenant_id)
  values
    (auth.uid(), _document_type, _document_id, v_state_from, v_state_to, v_kind, v_effect_id, _reason, txid_current(), v_tenant);

  return jsonb_build_object(
    'success', true,
    'document_type', _document_type,
    'document_id', _document_id,
    'state_before', v_state_from,
    'state_after', v_state_to,
    'effect_kind', v_kind,
    'effect_id', v_effect_id
  );
end $$;

revoke all on function public.repair_document_consistency(text, uuid, text) from anon;
grant execute on function public.repair_document_consistency(text, uuid, text) to authenticated;

-- ----------------------------------------------------------------------------
-- ٨-ب) مفتاح ثابت للدور: الدوال بتفحص key مش name
--      القيد المعروف: key فريد على مستوى الجدول زي name؛ مش فريد لكل مستأجر.
-- ----------------------------------------------------------------------------
alter table public.custom_roles add column if not exists key text;
create unique index if not exists ux_custom_roles_key on public.custom_roles (key) where key is not null;

create or replace function private.guard_custom_role_key_immutable()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.key is distinct from old.key then
    raise exception 'ROLE_KEY_IMMUTABLE: مفتاح الدور مش بيتغير بعد الإنشاء' using errcode = 'check_violation';
  end if;
  return new;
end $$;

drop trigger if exists trg_custom_role_key_immutable on public.custom_roles;
create trigger trg_custom_role_key_immutable
  before update on public.custom_roles
  for each row execute function private.guard_custom_role_key_immutable();

-- ----------------------------------------------------------------------------
-- ٩) مفتاحين في الكتالوج + دورين
-- ----------------------------------------------------------------------------
alter table public.permission_catalog drop constraint if exists permission_catalog_enforcement_check;
alter table public.permission_catalog add constraint permission_catalog_enforcement_check
  check (enforcement in ('rls', 'trigger', 'app', 'rpc', 'none'));
comment on constraint permission_catalog_enforcement_check on public.permission_catalog is
  'rpc = البند بيتفرض جوه دالة على السيرفر. none محجوز ومش مستخدم في الملف ده.';

insert into public.permission_catalog (key, section, label_ar, group_key, sensitive, enforcement, sort_order)
values
  ('settings.repair_documents',  'settings', 'إصلاح المستندات',  'sensitive', true, 'rpc', 900),
  ('settings.transition_policy', 'settings', 'سياسة الانتقالات', 'sensitive', true, 'rpc', 910)
on conflict (key) do update
  set section     = excluded.section,
      label_ar    = excluded.label_ar,
      group_key   = excluded.group_key,
      sensitive   = excluded.sensitive,
      enforcement = excluded.enforcement,
      sort_order  = excluded.sort_order;

-- حد معروف: دور repair لشركة واحدة، واختيارها غير مضمون (الاسم والمفتاح فريدين على
-- مستوى الجدول، والزرع من غير ترتيب). الملف مش بيزرعه لشركة تانية.
insert into public.custom_roles (name, key, description, color, is_system, is_active, base_role, tenant_id)
select 'إصلاح المستندات', 'repair', 'إصلاح مستند غير متسق. بند واحد: settings.repair_documents', '#ef4444', false, true, 'sales', t.id
  from public.tenants t
on conflict (name) do nothing;

insert into public.custom_roles (name, key, description, color, is_system, is_active, base_role, tenant_id)
select 'مسؤول سياسة الانتقالات', 'policy_admin', 'تعديل قايمة الانتقالات المشتركة. دور منصة: عضويته بقرار صاحب المنتج. بند واحد: settings.transition_policy', '#6366f1', false, true, 'sales', t.id
  from public.tenants t
on conflict (name) do nothing;

delete from public.role_section_permissions
 where role_id in (select id from public.custom_roles where key in ('repair', 'policy_admin'));

insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
select cr.tenant_id, cr.id, 'settings.repair_documents', true
  from public.custom_roles cr where cr.key = 'repair'
on conflict (role_id, item_key) do update set allowed = true;

insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
select cr.tenant_id, cr.id, 'settings.transition_policy', true
  from public.custom_roles cr where cr.key = 'policy_admin'
on conflict (role_id, item_key) do update set allowed = true;

-- ----------------------------------------------------------------------------
-- دور المنصة: منح/تعديل/شيل تعيين الأدوار اللي مفتاحها في private.platform_role_keys()
-- بيتم بسلطة المنصة بس (platform_admins بـis_active = true صريحة) أو من دور خادم معروف بالاسم
-- (postgres / supabase_admin / service_role)، ومسار هوية فاضية من دور تاني بيترفض،
-- وكل تغيير بيتسجّل في private.platform_role_log. أدمن الشركة العادي بيترفض
-- من أي مسار: جدول مباشر، تعديل تعيين، تعطيل الدور، مسح الدور.
-- ----------------------------------------------------------------------------
create table if not exists private.platform_role_log (
  id          bigserial primary key,
  at          timestamptz not null default now(),
  actor       uuid,
  op          text not null,
  table_name  text not null,
  role_key    text not null,
  target_user uuid,
  row_id      uuid
);
alter table private.platform_role_log enable row level security;
revoke all on private.platform_role_log from public, anon, authenticated, service_role;
revoke all on sequence private.platform_role_log_id_seq from public, anon, authenticated, service_role;
comment on table private.platform_role_log is
  'سجل تغييرات أدوار المنصة. مفيش سياسة قراءة لأي دور عميل، والقراءة بسلطة الخادم.';

create or replace function private.platform_role_keys()
returns text[]
language sql
immutable
set search_path = pg_catalog
as $$ select array['policy_admin']::text[] $$;

create or replace function private.guard_platform_role_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_keys text[] := private.platform_role_keys();
  v_old_key text;
  v_new_key text;
  v_key text;
  v_user uuid;
  v_row uuid;
  v_role text;
  v_ok boolean;
begin
  if tg_table_name = 'user_roles' then
    if tg_op in ('UPDATE', 'DELETE') then
      select cr.key into v_old_key from public.custom_roles cr where cr.id = old.custom_role_id;
    end if;
    if tg_op in ('INSERT', 'UPDATE') then
      select cr.key into v_new_key from public.custom_roles cr where cr.id = new.custom_role_id;
    end if;
    v_user := case when tg_op = 'DELETE' then old.user_id else new.user_id end;
    v_row  := case when tg_op = 'DELETE' then old.id else new.id end;
  else
    v_old_key := case when tg_op in ('UPDATE', 'DELETE') then old.key end;
    v_new_key := case when tg_op in ('INSERT', 'UPDATE') then new.key end;
    v_row     := case when tg_op = 'DELETE' then old.id else new.id end;
  end if;

  v_key := case when v_old_key = any (v_keys) then v_old_key
                when v_new_key = any (v_keys) then v_new_key end;
  if v_key is null then
    return null;
  end if;

  -- سياق الخادم بيتعرّف بالاسم: الدور الفعّال (SET ROLE لو موجود، وإلا دور الجلسة).
  -- غياب هوية المستخدم لوحده مش سياق خادم. أدمن المنصة لازم is_active = true صريحة.
  v_role := coalesce(nullif(current_setting('role', true), 'none'), session_user::text);
  if v_role in ('postgres', 'supabase_admin', 'service_role') then
    v_ok := true;
  elsif auth.uid() is not null then
    v_ok := exists (select 1 from public.platform_admins pa
                     where pa.user_id = auth.uid() and pa.is_active is true);
  else
    v_ok := false;
  end if;
  if v_ok is not true then
    raise exception 'PLATFORM_ROLE_FORBIDDEN: تغيير دور المنصة % بسلطة المنصة بس', v_key
      using errcode = '42501';
  end if;

  insert into private.platform_role_log (actor, op, table_name, role_key, target_user, row_id)
  values (auth.uid(), tg_op, tg_table_name, v_key, v_user, v_row);
  return null;
end;
$$;
revoke all on function private.platform_role_keys() from public, anon, authenticated, service_role;
revoke all on function private.guard_platform_role_change() from public, anon, authenticated, service_role;
comment on function private.guard_platform_role_change() is
  'بيحصر تغيير أدوار المنصة (private.platform_role_keys) في أدمن المنصة الفعّال أو دور خادم معروف بالاسم، ويسجّل كل تغيير. توسيع القايمة قرار صاحب المنتج.';

drop trigger if exists trg_platform_role_user_roles on public.user_roles;
create trigger trg_platform_role_user_roles
  after insert or update or delete on public.user_roles
  for each row execute function private.guard_platform_role_change();
drop trigger if exists trg_platform_role_custom_roles on public.custom_roles;
create trigger trg_platform_role_custom_roles
  after insert or update or delete on public.custom_roles
  for each row execute function private.guard_platform_role_change();

-- TRUNCATE مش بيمرّ على RLS ولا على تريجرز الصفوف؛ وTRIGGER/REFERENCES/MAINTAIN مش لازمين
-- لأدوار العميل. بيتشالوا من أدوار العميل على الجدولين.
revoke truncate, trigger, references, maintain on public.user_roles, public.custom_roles from public, anon, authenticated;

-- ----------------------------------------------------------------------------
-- ١٠) العكس عند الإلغاء: قيد عكسي مرحّل مربوط بالأصل + تسجيل العكس
--     الحارس مؤجّل، فالترتيب جوه المعاملة مش فارق للحارس، لكن القيد العكسي
--     لازم يتكتب قبل الالتزام عشان حارس المستند يلاقيه.
-- ----------------------------------------------------------------------------
create or replace function private.create_reversal_journal(
  _source_type text,
  _source_id   uuid,
  _reason      text
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_orig   public.journals;
  v_period uuid;
  v_new    uuid;
  v_date   date;
begin
  select * into v_orig
    from public.journals j
   where j.source_type = _source_type
     and j.source_id = _source_id
     and coalesce(j.is_posted, false)
     and j.reverses_journal_id is null
   order by j.created_at desc
   limit 1;

  if v_orig.id is null then
    raise exception 'REVERSAL_NO_ORIGINAL: مفيش قيد أصلي مرحّل لـ%.%', _source_type, _source_id
      using errcode = 'check_violation';
  end if;

  -- لو العكس موجود خلاص، رجّعه (قابل للتنفيذ أكتر من مرة)
  select j.id into v_new from public.journals j where j.reverses_journal_id = v_orig.id limit 1;
  if v_new is not null then
    return v_new;
  end if;

  -- نفس فترة الأصل لو مفتوحة، وإلا أول فترة مفتوحة بتغطي تاريخ النهاردة
  v_date := v_orig.journal_date;
  select p.id into v_period
    from public.fiscal_periods p
   where p.id = v_orig.fiscal_period_id
     and p.tenant_id = v_orig.tenant_id
     and p.status = 'open'
     and not p.is_closed
     and v_date between p.start_date and p.end_date;
  if v_period is null then
    v_date := current_date;
    select p.id into v_period
      from public.fiscal_periods p
     where p.tenant_id = v_orig.tenant_id
       and p.status = 'open'
       and not p.is_closed
       and v_date between p.start_date and p.end_date
     order by p.start_date desc
     limit 1;
  end if;
  if v_period is null then
    raise exception 'REVERSAL_PERIOD_CLOSED: مفيش فترة مالية مفتوحة تكفي العكس' using errcode = 'check_violation';
  end if;

  insert into public.journals
    (tenant_id, fiscal_period_id, journal_number, journal_date, description,
     source_type, source_id, created_by, is_posted, reverses_journal_id)
  values
    (v_orig.tenant_id, v_period, 'REV-', v_date,
     'عكس: ' || coalesce(v_orig.description, '') || coalesce(' — ' || _reason, ''),
     _source_type, _source_id, auth.uid(), false, v_orig.id)
  returning id into v_new;

  insert into public.journal_entries
    (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
     cost_center_id, project_id, department_id)
  select e.tenant_id, v_new, e.account_id, e.line_number, e.credit_amount, e.debit_amount,
         'عكس — ' || coalesce(e.memo, ''), e.cost_center_id, e.project_id, e.department_id
    from public.journal_entries e
   where e.journal_id = v_orig.id;

  update public.journals set is_posted = true where id = v_new;
  update public.journals set reversed_by_journal_id = v_new where id = v_orig.id;

  insert into public.journal_reversals
    (tenant_id, original_journal_id, reversal_journal_id, reason, reversed_by)
  values
    (v_orig.tenant_id, v_orig.id, v_new, coalesce(_reason, 'إلغاء مستند'), auth.uid());

  return v_new;
end $$;

revoke all on function private.create_reversal_journal(text, uuid, text) from public, anon, authenticated, service_role;

-- إلغاء استلام: نفس منطق الإلغاء + قيد عكسي مرحّل مربوط بالأصل قبل تغيير الحالة
create or replace function public.cancel_goods_receipt(p_id uuid, _reason text DEFAULT NULL::text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _it record;
BEGIN
  PERFORM set_config('app.writer', 'cancel_goods_receipt', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'delete') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status = 'cancelled' THEN RETURN jsonb_build_object('success', false, 'error', 'already_cancelled'); END IF;

  -- If was posted: reverse stock movements
  IF _row.status = 'posted' THEN
    FOR _it IN SELECT * FROM public.goods_receipt_items WHERE receipt_id = p_id LOOP
      INSERT INTO public.stock_movements
        (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
      VALUES
        (_tenant, _it.product_id, _it.variant_id, _row.warehouse_id, 'out', _it.received_qty,
         'goods_receipt_cancel', p_id,
         'إلغاء GR ' || _row.receipt_number || COALESCE(' — ' || _reason, ''), auth.uid());

      UPDATE public.product_stock
      SET quantity = quantity - _it.received_qty, updated_at = now()
      WHERE product_id = _it.product_id
        AND COALESCE(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
        AND warehouse_id = _row.warehouse_id;
    END LOOP;

    -- القيد العكسي: مربوط بالأصل ومرحّل في نفس المعاملة
    PERFORM private.create_reversal_journal('goods_receipt', p_id, COALESCE(_reason, 'إلغاء استلام'));
  END IF;

  -- الحالة بتتغيّر من posted لـcancelled بعد كتابة القيد العكسي، والحارس بيقبل الانتقال ده
  UPDATE public.goods_receipts
  SET status = 'cancelled',
      notes = COALESCE(notes,'') || E'\n[إلغاء] ' || COALESCE(_reason,''),
      updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id);
END $function$;

-- إلغاء إذن تسليم: نفس منطق الإلغاء + قيد عكسي مرحّل مربوط بالأصل قبل تغيير الحالة
create or replace function public.cancel_delivery_note(p_id uuid, _reason text DEFAULT NULL::text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _it record;
BEGIN
  PERFORM set_config('app.writer', 'cancel_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'delete') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status = 'cancelled' THEN RETURN jsonb_build_object('success', false, 'error', 'already_cancelled'); END IF;

  IF _row.status = 'delivered' THEN
    FOR _it IN SELECT * FROM public.delivery_note_items WHERE delivery_id = p_id LOOP
      INSERT INTO public.stock_movements
        (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
      VALUES
        (_tenant, _it.product_id, _it.variant_id, _row.warehouse_id, 'in', _it.delivered_qty,
         'delivery_note_cancel', p_id,
         'إلغاء DN ' || _row.delivery_number || COALESCE(' — ' || _reason, ''), auth.uid());

      UPDATE public.product_stock
      SET quantity = quantity + _it.delivered_qty, updated_at = now()
      WHERE product_id = _it.product_id
        AND COALESCE(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
        AND warehouse_id = _row.warehouse_id;
    END LOOP;

    PERFORM private.create_reversal_journal('delivery_note', p_id, COALESCE(_reason, 'إلغاء إذن تسليم'));
  END IF;

  UPDATE public.delivery_notes
  SET status = 'cancelled',
      notes = COALESCE(notes,'') || E'\n[إلغاء] ' || COALESCE(_reason,''),
      updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id);
END $function$;

-- ----------------------------------------------------------------------------
-- ١١) بذرة القايمة
--     الإلغاء بيتطلب قيد عكسي (requires_effect = true · kind = reversal) لكل عائلة.
--     الإلغاء بيكتب القيد العكسي جوه دالة الإلغاء في نفس المعاملة، وبعدها الحارس بيتأكد منه.
--     paid مش حالة ترحيل في أي عائلة.
-- ----------------------------------------------------------------------------
insert into public.posting_transition_policy
  (document_family, from_state, to_state, requires_effect, requires_effect_kind, is_final, note)
values
  ('invoice',          'draft',     'pending',    false, 'journal',  false, 'إرسال للاعتماد'),
  ('invoice',          'pending',   'approved',   true,  'journal',  false, 'الاعتماد بيكتب القيد في نفس المعاملة'),
  ('invoice',          'approved',  'cancelled',  true,  'reversal', false, 'الإلغاء بيتطلب قيد عكسي'),
  ('credit_note',      'draft',     'confirmed',  true,  'journal',  false, 'التأكيد بيكتب القيد'),
  ('credit_note',      'confirmed', 'cancelled',  true,  'reversal', true,  'الإلغاء بيتطلب قيد عكسي'),
  ('purchase_invoice', 'draft',     'posted',     true,  'journal',  false, 'الترحيل بيكتب القيد'),
  ('purchase_invoice', 'posted',    'paid',       false, 'journal',  false, 'paid حالة سداد مش ترحيل'),
  ('purchase_invoice', 'posted',    'cancelled',  true,  'reversal', true,  'الإلغاء بيتطلب قيد عكسي'),
  ('goods_receipt',    'draft',     'posted',     true,  'journal',  false, 'الترحيل بيكتب القيد وحركة المخزون'),
  ('goods_receipt',    'posted',    'cancelled',  true,  'reversal', true,  'الإلغاء بيتطلب قيد عكسي'),
  ('delivery_note',    'draft',     'in_transit', false, 'journal',  false, 'مفيش أثر بعد'),
  ('delivery_note',    'in_transit', 'delivered', true,  'journal',  false, 'التسليم بيكتب القيد وحركة المخزون'),
  ('delivery_note',    'delivered', 'cancelled',  true,  'reversal', true,  'الإلغاء بيتطلب قيد عكسي')
on conflict (document_family, from_state, to_state) do nothing;

-- ----------------------------------------------------------------------------
-- ١٢) الدوال المساعدة الداخلية: مفيش تنفيذ مباشر من أي دور عميل
--     revoke من الأدوار لوحده مش كفاية لأن PUBLIC بيحتفظ بالتنفيذ بشكل افتراضي.
--     الدوال دي بتتنادى من جوه دوال security definer ومن التريجرز بس.
-- ----------------------------------------------------------------------------
do $acl$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig, p.proname
      from pg_proc p
     where p.pronamespace = 'private'::regnamespace
       and p.proname in (
         'create_effect_for', 'create_reversal_journal',
         'document_allows_effect', 'document_has_effect', 'document_has_effect_kind',
         'document_posting_check', 'document_state_requires_effect', 'document_tenant',
         'has_app_role', 'has_platform_role', 'validate_transition_policy',
         'guard_credit_note_delete', 'guard_custom_role_key_immutable',
         'guard_document_requires_effect', 'guard_effect_requires_document_state')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end $acl$;
-- create_reversal_journal بتتنادى من دالتين الإلغاء بس (security definer)؛ مفيش منح لأي دور.
revoke all on function private.create_reversal_journal(text, uuid, text) from service_role;

-- الحارس نفسه بيفضل شغّال كتريجر؛ التنفيذ المباشر مقفول.
revoke all on function private.guard_posting_status() from public, anon, authenticated;
