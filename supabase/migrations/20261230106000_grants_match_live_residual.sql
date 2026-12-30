-- 20261230106000_grants_match_live_residual
-- بيسحب الـ47 صلاحية اللي فضلت مفتوحة في البناء ومقفولة على الشغّالة،
-- بعد 20261230095000_grants_match_live. القايمة اتقاست من كتالوج الشغّالة
-- وبناء فرع أ (nazra_a) بنفس الاستعلام: كل سحب مربوط بكائن وباسمه.
-- مفيش REVOKE أعمى، ومفيش سحب على كائن مش موجود: الجداول والدوال دي
-- موجودة في البناء، والسحب بيتنفذ عليها بالاسم.

-- ١) صلاحيات الجداول (30)
revoke delete on table public.activity_logs from authenticated;
revoke update on table public.activity_logs from authenticated;
revoke delete on table public.audit_trail from authenticated;
revoke insert on table public.audit_trail from authenticated;
revoke references on table public.audit_trail from authenticated;
revoke trigger on table public.audit_trail from authenticated;
revoke update on table public.audit_trail from authenticated;
revoke delete on table public.tenant_appearance from authenticated;
revoke insert on table public.tenant_appearance from authenticated;
revoke maintain on table public.tenant_appearance from authenticated;
revoke references on table public.tenant_appearance from authenticated;
revoke select on table public.tenant_appearance from authenticated;
revoke trigger on table public.tenant_appearance from authenticated;
revoke update on table public.tenant_appearance from authenticated;
revoke delete on table public.tenant_appearance from postgres;
revoke insert on table public.tenant_appearance from postgres;
revoke maintain on table public.tenant_appearance from postgres;
revoke references on table public.tenant_appearance from postgres;
revoke select on table public.tenant_appearance from postgres;
revoke trigger on table public.tenant_appearance from postgres;
revoke truncate on table public.tenant_appearance from postgres;
revoke update on table public.tenant_appearance from postgres;
revoke delete on table public.tenant_appearance from service_role;
revoke insert on table public.tenant_appearance from service_role;
revoke maintain on table public.tenant_appearance from service_role;
revoke references on table public.tenant_appearance from service_role;
revoke select on table public.tenant_appearance from service_role;
revoke trigger on table public.tenant_appearance from service_role;
revoke truncate on table public.tenant_appearance from service_role;
revoke update on table public.tenant_appearance from service_role;

-- ٢) صلاحيات الدوال (17)
revoke execute on function public._has_posted_journal(text, uuid) from authenticated;
revoke execute on function public._has_posted_journal(text, uuid) from postgres;
revoke execute on function public._has_posted_journal(text, uuid) from service_role;
revoke execute on function public._resolve_open_period(uuid, date) from postgres;
revoke execute on function public._resolve_open_period(uuid, date) from service_role;
revoke execute on function public.posting_policy_activation_append_only() from authenticated;
revoke execute on function public.posting_policy_activation_append_only() from postgres;
revoke execute on function public.posting_policy_activation_append_only() from service_role;
revoke execute on function public.repair_log_append_only() from authenticated;
revoke execute on function public.repair_log_append_only() from postgres;
revoke execute on function public.repair_log_append_only() from service_role;
revoke execute on function public.repair_metrics_snapshot_append_only() from authenticated;
revoke execute on function public.repair_metrics_snapshot_append_only() from postgres;
revoke execute on function public.repair_metrics_snapshot_append_only() from service_role;
revoke execute on function public.touch_tenant_appearance() from authenticated;
revoke execute on function public.touch_tenant_appearance() from postgres;
revoke execute on function public.touch_tenant_appearance() from service_role;
