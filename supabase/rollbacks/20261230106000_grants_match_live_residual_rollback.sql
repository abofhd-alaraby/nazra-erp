-- rollback: 20261230106000_grants_match_live_residual
-- بيسحب الـ47 صلاحية اللي فضلت مفتوحة في البناء ومقفولة على الشغّالة،
-- بعد 20261230095000_grants_match_live. القايمة اتقاست من كتالوج الشغّالة
-- وبناء فرع أ (nazra_a) بنفس الاستعلام: كل سحب مربوط بكائن وباسمه.
-- مفيش REVOKE أعمى، ومفيش سحب على كائن مش موجود: الجداول والدوال دي
-- موجودة في البناء، والسحب بيتنفذ عليها بالاسم.

-- حارس الأساس: الرجوع بيتوقف لو الميجريشن مش مطبّق على القاعدة دي.
-- السبب: على قاعدة الشغّالة الكائنات دي كانت موجودة قبل الميجريشن، فتنفيذ الرجوع
-- عليها بيسقط كائنات مالمسهاش الميجريشن. الحارس بيمنع التنفيذ على قاعدة مش مطبّق عليها.
do $$
begin
  if not exists (
    select 1 from public.migration_log
    where filename like '20261230106000_grants_match_live_residual%'
  ) then
    raise exception 'rollback 20261230106000: الميجريشن مش مطبق على القاعدة دي — الرجوع متوقف';
  end if;
end $$;

-- ١) صلاحيات الجداول (30)
grant delete on table public.activity_logs to authenticated;
grant update on table public.activity_logs to authenticated;
grant delete on table public.audit_trail to authenticated;
grant insert on table public.audit_trail to authenticated;
grant references on table public.audit_trail to authenticated;
grant trigger on table public.audit_trail to authenticated;
grant update on table public.audit_trail to authenticated;
grant delete on table public.tenant_appearance to authenticated;
grant insert on table public.tenant_appearance to authenticated;
grant maintain on table public.tenant_appearance to authenticated;
grant references on table public.tenant_appearance to authenticated;
grant select on table public.tenant_appearance to authenticated;
grant trigger on table public.tenant_appearance to authenticated;
grant update on table public.tenant_appearance to authenticated;
grant delete on table public.tenant_appearance to postgres;
grant insert on table public.tenant_appearance to postgres;
grant maintain on table public.tenant_appearance to postgres;
grant references on table public.tenant_appearance to postgres;
grant select on table public.tenant_appearance to postgres;
grant trigger on table public.tenant_appearance to postgres;
grant truncate on table public.tenant_appearance to postgres;
grant update on table public.tenant_appearance to postgres;
grant delete on table public.tenant_appearance to service_role;
grant insert on table public.tenant_appearance to service_role;
grant maintain on table public.tenant_appearance to service_role;
grant references on table public.tenant_appearance to service_role;
grant select on table public.tenant_appearance to service_role;
grant trigger on table public.tenant_appearance to service_role;
grant truncate on table public.tenant_appearance to service_role;
grant update on table public.tenant_appearance to service_role;

-- ٢) صلاحيات الدوال (17)
grant execute on function public._has_posted_journal(text, uuid) to authenticated;
grant execute on function public._has_posted_journal(text, uuid) to postgres;
grant execute on function public._has_posted_journal(text, uuid) to service_role;
grant execute on function public._resolve_open_period(uuid, date) to postgres;
grant execute on function public._resolve_open_period(uuid, date) to service_role;
grant execute on function public.posting_policy_activation_append_only() to authenticated;
grant execute on function public.posting_policy_activation_append_only() to postgres;
grant execute on function public.posting_policy_activation_append_only() to service_role;
grant execute on function public.repair_log_append_only() to authenticated;
grant execute on function public.repair_log_append_only() to postgres;
grant execute on function public.repair_log_append_only() to service_role;
grant execute on function public.repair_metrics_snapshot_append_only() to authenticated;
grant execute on function public.repair_metrics_snapshot_append_only() to postgres;
grant execute on function public.repair_metrics_snapshot_append_only() to service_role;
grant execute on function public.touch_tenant_appearance() to authenticated;
grant execute on function public.touch_tenant_appearance() to postgres;
grant execute on function public.touch_tenant_appearance() to service_role;
