-- 20261205160000_add_period_reopen_and_tenant_notification
-- Adds the three RPCs the application already calls but that were never created:
--   public.create_tenant_notification(target_user_id, title, message, notification_type, link) -> uuid
--   public.request_period_reopen(_period_id, _reason) -> uuid
--   public.resolve_period_reopen(_request_id, _approve, _reason) -> void
-- Signatures are taken from the call sites:
--   src/lib/repositories/notificationsRepository.ts:40
--   src/lib/repositories/financialApprovalRepository.ts:6,15
-- and from the previously shipped declaration in src/integrations/supabase/types.ts.
-- Rollback: /downloads/nazra-review/dec05/20261205160000_rollback.sql

-- ---------------------------------------------------------------------------
-- 1. create_tenant_notification
--    Tenant is derived server-side (never accepted from the client).
--    Duplicate suppression: same user + title + link + tenant within the same
--    day returns the existing notification id instead of inserting a second row.
--    useAlertNotifier already dedupes client-side via existingTodayKeys; this is
--    the server-side guarantee.
-- ---------------------------------------------------------------------------
create or replace function public.create_tenant_notification(
  target_user_id uuid,
  title text,
  message text,
  notification_type text default 'info',
  link text default null
)
returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := public.get_current_tenant();
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501',
      hint = 'لازم تسجيل الدخول.';
  end if;
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501',
      hint = 'لا توجد مؤسسة مرتبطة بالمستخدم.';
  end if;
  if create_tenant_notification.target_user_id is null
     or create_tenant_notification.title is null
     or create_tenant_notification.message is null then
    raise exception 'MISSING_REQUIRED_ARGUMENT' using errcode = '22023',
      hint = 'target_user_id و title و message مطلوبين.';
  end if;
  if not exists (
    select 1 from public.user_tenants ut
     where ut.user_id = create_tenant_notification.target_user_id
       and ut.tenant_id = v_tenant
  ) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = '42501',
      hint = 'المستخدم المستهدف ليس عضوًا في هذه المؤسسة.';
  end if;

  select n.id into v_id
    from public.notifications n
   where n.tenant_id = v_tenant
     and n.user_id = create_tenant_notification.target_user_id
     and n.title = create_tenant_notification.title
     and coalesce(n.link, '') = coalesce(create_tenant_notification.link, '')
     and n.created_at >= date_trunc('day', now())
   order by n.created_at
   limit 1;
  if v_id is not null then
    return v_id;
  end if;

  insert into public.notifications (user_id, tenant_id, title, message, type, link, is_read)
  values (
    create_tenant_notification.target_user_id,
    v_tenant,
    create_tenant_notification.title,
    create_tenant_notification.message,
    coalesce(nullif(create_tenant_notification.notification_type, ''), 'info'),
    create_tenant_notification.link,
    false
  )
  returning id into v_id;

  return v_id;
end
$function$;

-- ---------------------------------------------------------------------------
-- 2. request_period_reopen
--    Only a closed period can be reopened, and only one pending request per
--    period is allowed. The request row is what financialApprovalRepository.list()
--    reads back (public.approval_requests).
-- ---------------------------------------------------------------------------
create or replace function public.request_period_reopen(_period_id uuid, _reason text)
returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := public.get_current_tenant();
  v_closed boolean;
  v_existing uuid;
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501',
      hint = 'لازم تسجيل الدخول.';
  end if;
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501',
      hint = 'لا توجد مؤسسة مرتبطة بالمستخدم.';
  end if;

  select fp.is_closed into v_closed
    from public.fiscal_periods fp
   where fp.id = _period_id and fp.tenant_id = v_tenant;
  if not found then
    raise exception 'PERIOD_NOT_FOUND' using errcode = 'P0002',
      hint = 'الفترة المالية غير موجودة في هذه المؤسسة.';
  end if;
  if v_closed is not true then
    raise exception 'PERIOD_NOT_CLOSED' using errcode = 'P0001',
      hint = 'الفترة المالية مفتوحة بالفعل، مفيش داعي لطلب فتحها.';
  end if;

  select ar.id into v_existing
    from public.approval_requests ar
   where ar.tenant_id = v_tenant
     and ar.entity_id = _period_id
     and ar.request_type = 'period_reopen'
     and ar.status = 'pending'
   limit 1;
  if v_existing is not null then
    raise exception 'REOPEN_ALREADY_PENDING' using errcode = 'P0001',
      hint = 'يوجد طلب فتح قيد المراجعة لنفس الفترة بالفعل.';
  end if;

  insert into public.approval_requests (entity_id, request_type, reason, requested_by, status, tenant_id)
  values (_period_id, 'period_reopen', coalesce(_reason, ''), auth.uid(), 'pending', v_tenant)
  returning id into v_id;

  return v_id;
end
$function$;

-- ---------------------------------------------------------------------------
-- 3. resolve_period_reopen
--    Approving reopens the period (is_closed=false, closed_at/closed_by cleared).
--    Roles mirror the other financial write functions: admin / accountant.
-- ---------------------------------------------------------------------------
create or replace function public.resolve_period_reopen(_request_id uuid, _approve boolean, _reason text default null)
returns void
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_tenant uuid := public.get_current_tenant();
  v_role text;
  v_req record;
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501',
      hint = 'لازم تسجيل الدخول.';
  end if;
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501',
      hint = 'لا توجد مؤسسة مرتبطة بالمستخدم.';
  end if;

  select ur.role::text into v_role
    from public.user_roles ur
   where ur.user_id = auth.uid()
     and (ur.tenant_id = v_tenant or ur.tenant_id is null)
   order by (ur.tenant_id = v_tenant) desc nulls last
   limit 1;
  if v_role is null or v_role not in ('admin', 'accountant') then
    raise exception 'Insufficient privileges' using errcode = '42501',
      hint = 'البت في طلبات فتح الفترات متاح للمدير أو المحاسب فقط.';
  end if;

  select * into v_req
    from public.approval_requests ar
   where ar.id = _request_id and ar.tenant_id = v_tenant
   for update;
  if not found then
    raise exception 'REQUEST_NOT_FOUND' using errcode = 'P0002',
      hint = 'طلب الفتح غير موجود في هذه المؤسسة.';
  end if;
  if v_req.request_type <> 'period_reopen' then
    raise exception 'WRONG_REQUEST_TYPE' using errcode = 'P0001',
      hint = 'الطلب ده مش طلب فتح فترة مالية.';
  end if;
  if v_req.status <> 'pending' then
    raise exception 'REQUEST_ALREADY_RESOLVED' using errcode = 'P0001',
      hint = 'الطلب تم البت فيه بالفعل.';
  end if;

  if coalesce(_approve, false) then
    update public.fiscal_periods
       set is_closed = false, closed_at = null, closed_by = null,
           status = 'open', updated_at = now()
     where id = v_req.entity_id and tenant_id = v_tenant;

    update public.approval_requests
       set status = 'approved', resolved_by = auth.uid(), resolved_at = now(),
           resolution_reason = _reason
     where id = _request_id;
  else
    update public.approval_requests
       set status = 'rejected', resolved_by = auth.uid(), resolved_at = now(),
           resolution_reason = _reason
     where id = _request_id;
  end if;
end
$function$;

-- ---------------------------------------------------------------------------
-- Grants: same pattern as the other tenant functions.
-- ---------------------------------------------------------------------------
revoke all on function public.create_tenant_notification(uuid, text, text, text, text) from public;
revoke all on function public.request_period_reopen(uuid, text) from public;
revoke all on function public.resolve_period_reopen(uuid, boolean, text) from public;
revoke all on function public.create_tenant_notification(uuid, text, text, text, text) from anon;
revoke all on function public.request_period_reopen(uuid, text) from anon;
revoke all on function public.resolve_period_reopen(uuid, boolean, text) from anon;
grant execute on function public.create_tenant_notification(uuid, text, text, text, text) to authenticated, service_role;
grant execute on function public.request_period_reopen(uuid, text) to authenticated, service_role;
grant execute on function public.resolve_period_reopen(uuid, boolean, text) to authenticated, service_role;
