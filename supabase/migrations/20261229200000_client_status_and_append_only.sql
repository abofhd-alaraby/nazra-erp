-- 20261229200000_client_status_and_append_only
--
-- بند ٥: سبعة جداول عميل عنده UPDATE على عمود الحالة ومفيش حارس.
-- التصنيف بالتلاتة أنواع، والحل مختلف لكل نوع.
--
-- قبل أي تريجر: الكتابة دي المفروض تكون مسموحة لأي حد؟ لو لأ، العيب في المنح
-- مش في غياب التريجر. التريجر بيمنع الغلط جوه صلاحية موجودة؛ لو الصلاحية نفسها
-- غلط، التريجر بيسيب الباب مفتوح ويحط حارس على أوضة جواه.
--
-- ١. approval_records  — سجل اعتماد. تعديله محو أثر، مش تعديل بيانات. append-only.
-- ٢. payment_promises  — وعد سداد. العميل ميقفلش وعده بنفسه. الحالة من جهة الشركة.
-- ٣. الأربعة التشغيلية — العميل مالوش لازمة عنده UPDATE عليها أصلًا. تضييق منح.
-- ٤. tenant_projects   — شغل مش فلوس. تريجر بيمنع العميل من تغيير الحالة.

-- ── ١. approval_records: append-only ─────────────────────────────────────────
revoke update, delete, truncate, trigger on public.approval_records from authenticated, anon;
grant select, insert on public.approval_records to authenticated;

create or replace function public.approval_records_append_only()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  raise exception 'APPROVAL_RECORDS_APPEND_ONLY: سجل الاعتماد بيتكتب مرة ومبيتعدلش — التغيير بقيد جديد جنبه'
    using errcode = '42501';
end;
$function$;

drop trigger if exists approval_records_no_update on public.approval_records;
create trigger approval_records_no_update before update on public.approval_records
  for each row execute function public.approval_records_append_only();

drop trigger if exists approval_records_no_delete on public.approval_records;
create trigger approval_records_no_delete before delete on public.approval_records
  for each row execute function public.approval_records_append_only();

drop trigger if exists approval_records_no_truncate on public.approval_records;
create trigger approval_records_no_truncate before truncate on public.approval_records
  for each statement execute function public.approval_records_append_only();

-- ── ٢. payment_promises: الحالة من جهة الشركة بس ─────────────────────────────
create or replace function public.block_client_promise_status_change()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  -- مفيش SECURITY DEFINER هنا بقصد: جوه دالة definer الـcurrent_user بيبقى
  -- مالك الدالة (postgres)، فالشرط كان هيبقى false دايمًا والحارس مايشتغلش.
  if current_user in ('authenticated','anon') and NEW.status is distinct from OLD.status then
    raise exception 'PROMISE_STATUS_CLIENT_FORBIDDEN: تغيير حالة وعد السداد من العميل ممنوع — بيتغير من جهة الشركة'
      using errcode = '42501';
  end if;
  return NEW;
end;
$function$;

drop trigger if exists trg_block_client_promise_status on public.payment_promises;
create trigger trg_block_client_promise_status before update on public.payment_promises
  for each row execute function public.block_client_promise_status_change();

-- ── ٣. الأربعة التشغيلية: تضييق المنح ───────────────────────────────────────
-- العميل بيقرا بس. الكتابة من الدوال (definer) مش من PostgREST.
revoke insert, update, delete, truncate on public.pdf_export_jobs          from authenticated, anon;
revoke insert, update, delete, truncate on public.restore_snapshots        from authenticated, anon;
revoke insert, update, delete, truncate on public.dispatcher_event_executions from authenticated, anon;
revoke insert, update, delete, truncate on public.domain_events            from authenticated, anon;

grant select on public.pdf_export_jobs             to authenticated;
grant select on public.restore_snapshots           to authenticated;
grant select on public.dispatcher_event_executions to authenticated;
grant select on public.domain_events               to authenticated;

-- ── ٤. tenant_projects: شغل مش فلوس ─────────────────────────────────────────
create or replace function public.block_client_project_status_change()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  if current_user in ('authenticated','anon') and NEW.status is distinct from OLD.status then
    raise exception 'PROJECT_STATUS_CLIENT_FORBIDDEN: تغيير حالة المشروع من العميل ممنوع'
      using errcode = '42501';
  end if;
  return NEW;
end;
$function$;

drop trigger if exists trg_block_client_project_status on public.tenant_projects;
create trigger trg_block_client_project_status before update on public.tenant_projects
  for each row execute function public.block_client_project_status_change();
