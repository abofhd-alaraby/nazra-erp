-- ============================================================================
-- W2-07 · ops_check: حارس الهوية الميّت
-- ----------------------------------------------------------------------------
-- العيب: `if current_user = 'authenticated' and (auth.uid() is null or not has_role(...))`.
-- جوّه دالة `SECURITY DEFINER`، `current_user` هو مالك الدالة (`postgres`)، فالشرط
-- الأول عمره ما يتحقق ⇒ الحارس ما بيشتغلش أبدًا. القياس: أدمن شركة وسيلز بيرجّعوا
-- نفس الرد `{"critical": 1, …}` — أي مستخدم مسجّل بياخد عدادات تشغيلية على كل الشركات.
--
-- الإصلاح: الفحص على `auth.uid()` نفسه. مسار الكرون (`service_role`, `auth.uid()` فاضي)
-- بيفضل شغال زي ما هو.
--
-- دورة الحياة: لقطة تعريف قبل التغيير (غير قابلة للاستبدال) + بصمة بعد التغيير،
-- وتراجع بيرجّع التعريف بالحرف ويرفض لو التعريف الحالي اتغيّر بعد الحزمة.
-- تراجع: supabase/rollbacks/20261231017000_w2_ops_check_guard_rollback.sql
-- ============================================================================
begin;

create schema if not exists private;
create table if not exists private.w2_definition_snapshot (
  run_tag     text not null,
  object_name text not null,
  signature   text,
  definition  text,
  primary key (run_tag, object_name)
);
alter table private.w2_definition_snapshot
  add column if not exists post_fingerprint text;

do $$
begin
  if exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-07') then
    raise exception 'W2-07: اللقطة موجودة بالفعل في private.w2_definition_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;

-- (مراجعة #93، اعتراض ٩) غياب الكائن بيتسجّل **صراحةً** (`existed = false`)، ومش
-- بيتخلط بفشل الالتقاط: الصف بيتكتب بنفس الـinsert، والتحقق بيفرّق بين الحالتين.
insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-07', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid), true
from pg_proc p where p.oid = to_regprocedure('public.ops_check()');

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-07', 'ops_check()', 'ops_check()', null, false
where to_regprocedure('public.ops_check()') is null;

do $$
declare _n int; _absent int; _present int;
begin
  select count(*),
         count(*) filter (where existed = false),
         count(*) filter (where existed = true)
    into _n, _absent, _present
    from private.w2_definition_snapshot where run_tag = 'W2-07';

  if _n <> 1 then
    raise exception 'W2-07: **فشل التقاط** — % صف بدل صف واحد بالظبط (مش غياب كائن)', _n;
  end if;
  if _absent = 1 then
    raise exception 'W2-07: الكائن public.ops_check() مش موجود قبل الحزمة — الحارس مفيش أصلاً';
  end if;
  if _present <> 1 then
    raise exception 'W2-07: صف الوجود مكتوب بلا تعريف محفوظ — مش هغيّر بلا أساس للتراجع';
  end if;
end $$;

CREATE OR REPLACE FUNCTION public.ops_check()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _neg int; _stale boolean; _pending int; _failed int; _failed_events bigint; _out jsonb;
begin
  -- (الموجة ٢، مراجعة #93) الحارس القديم كان بيقارن `current_user` بدور المستخدم، وجوّه
  -- دالة SECURITY DEFINER الـ`current_user` هو **مالك الدالة** مش المستدعي — فالمقارنة
  -- عمرها ما بتتحقق والحارس كان ميّت (اتقاس: سيلز وأدمن بيرجّعوا نفس الرد).
  -- الصح: الفحص على هوية المستدعي نفسه، والكرون بيدخل بـservice_role (auth.uid() فاضي).
  if auth.uid() is not null
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'ops_check: admin only' using errcode = '42501';
  end if;

  -- ١) مخزون سالب
  select count(*) into _neg from public.product_stock where quantity < 0;
  if _neg > 0 then
    perform public.ops_alert('stock_negative','critical','مخزون سالب',
      jsonb_build_object('rows', _neg));
  else
    perform public.ops_alert_clear('stock_negative');
  end if;

  -- ٢) نسخة احتياطية قديمة أو فاشلة (لو جدول السجل موجود)
  if to_regclass('public.backup_runs') is not null
     and to_regprocedure('public.backup_health()') is not null then
    select coalesce((public.backup_health())->>'alert','false')::boolean into _stale;
    if _stale then
      perform public.ops_alert('backup_stale','critical','النسخة الاحتياطية متأخرة أو فاشلة',
        public.backup_health());
    else
      perform public.ops_alert_clear('backup_stale');
    end if;
  else
    -- أخطر من النسخة المتأخرة: مفيش نظام نسخ احتياطي أصلًا
    perform public.ops_alert('backup_missing','critical','لا يوجد سجل نسخ احتياطي',
      '{}'::jsonb);
  end if;

  -- ٣) مستندات مرحلة بلا قيد (لو جدول سجل الترحيل موجود)
  if to_regclass('public.document_posting_log') is not null then
    select count(distinct l.document_id) into _pending
      from public.document_posting_log l
     where l.status is distinct from 'posted'
       and l.created_at < now() - interval '1 hour';
    if _pending > 0 then
      perform public.ops_alert('posting_pending','warning','مستندات بلا ترحيل أكثر من ساعة',
        jsonb_build_object('documents', _pending));
    else
      perform public.ops_alert_clear('posting_pending');
    end if;
  end if;

  -- ٤) فشل في الخلفية (حدث مستنزف)
  if to_regclass('public.event_dispatcher_backlog') is not null then
    select count(*), coalesce(sum(b.event_count),0) into _failed, _failed_events
      from public.event_dispatcher_backlog b
     where b.status = 'failed'
        or (b.status = 'pending' and b.oldest_event_at < now() - interval '1 hour');
    if _failed > 0 then
      perform public.ops_alert('background_failed','warning','أحداث فاشلة أو عالقة في الخلفية',
        jsonb_build_object('groups', _failed, 'events', _failed_events));
    else
      perform public.ops_alert_clear('background_failed');
    end if;
  end if;

  select jsonb_build_object(
    'open_alerts', (select count(*) from public.ops_alerts where closed_at is null),
    'critical',    (select count(*) from public.ops_alerts where closed_at is null and severity='critical'),
    'checked_at',  now()
  ) into _out;
  return _out;
end;
$function$;

update private.w2_definition_snapshot
   set post_fingerprint = md5(pg_get_functiondef('public.ops_check()'::regprocedure))
 where run_tag = 'W2-07';

-- بوابة التثبيت: الحارس القديم مش موجود، والحارس الجديد موجود، والمنح ما اتغيّرتش.
do $$
declare _d text; _post text;
begin
  select pg_get_functiondef('public.ops_check()'::regprocedure) into _d;
  if _d ~ 'current_user\s*=\s*''authenticated''' then
    raise exception 'W2-07: الحارس القديم (current_user) لسه موجود';
  end if;
  if _d !~ 'auth\.uid\(\) is not null' then
    raise exception 'W2-07: حارس auth.uid() مش موجود';
  end if;
  if _d !~ 'has_role\(auth\.uid\(\), ''admin''' then
    raise exception 'W2-07: فحص دور الأدمن مش موجود';
  end if;
  select post_fingerprint into _post from private.w2_definition_snapshot where run_tag = 'W2-07';
  if _post is null or _post <> md5(_d) then
    raise exception 'W2-07: بصمة ما بعد الحزمة مش مطابقة';
  end if;
  raise notice 'W2-07: حارس ops_check بقى على هوية المستدعي';
end $$;

commit;
