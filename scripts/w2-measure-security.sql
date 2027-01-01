-- ============================================================================
-- الموجة ٢ — الأمان والصلاحيات · سكربت قياس (قراءة فقط)
-- يعمل على أي قاعدة (منشورة أو بناء محلي). مخرجه جدول: item | metric | value
-- ============================================================================
with f as (
  select p.oid, p.proname, p.prosecdef, n.nspname,
         has_function_privilege('authenticated', p.oid, 'EXECUTE') as auth_exec,
         has_function_privilege('anon',          p.oid, 'EXECUTE') as anon_exec,
         p.prorettype = 'trigger'::regtype as is_trigger,
         pg_get_functiondef(p.oid) as def
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','private') and p.prokind = 'f'
),
sd as (select * from f where prosecdef and not is_trigger),
sd_auth as (select * from sd where auth_exec),
-- "بيكتب" = الجسم فيه جملة كتابة على جدول
sd_write as (
  select * from sd_auth
  where def ~* '(insert\s+into|update\s+[a-z_."]+\s+set|delete\s+from|truncate\s|alter\s+table)'
),
-- "بتتخطى فحص الهوية" = definer متاحة للمستخدم وفيها صفر إشارة لـ auth.uid()
sd_nouid as (select * from sd_auth where def !~* 'auth\.uid\(\)'),
-- مقاييس السياسات: أضعف سياسة لكل (جدول, أمر) = سياسة permissive بلا فحص صلاحية ولا شرط شركة
pol as (
  select tablename, cmd, policyname,
         coalesce(qual,'') as q, coalesce(with_check,'') as wc,
         (coalesce(qual,'') ~ 'tenant_id\s*=' or coalesce(with_check,'') ~ 'tenant_id\s*='
          or coalesce(qual,'') ~ 'get_current_tenant') as tenant_scoped,
         (coalesce(qual,'') ~ 'check_section_permission|check_permission_item|is_platform_admin'
          or coalesce(with_check,'') ~ 'check_section_permission|check_permission_item|is_platform_admin') as perm_checked
  from pg_policies
  where schemaname = 'public' and permissive = 'PERMISSIVE'
),
target_pol as (
  select tablename, cmd,
         count(*) as policies,
         count(*) filter (where not perm_checked) as without_perm_check,
         count(*) filter (where not perm_checked and not tenant_scoped) as without_any_gate
  from pol
  where (tablename, cmd) in (('invoice_items','DELETE'),('rate_limit_config','ALL'),('rate_limit_config','SELECT'),
                             ('fiscal_periods','UPDATE'))
  group by 1,2
),
body as (
  select
    (select def from f where proname='user_permission_matrix' limit 1) as ppm,
    (select def from f where proname='purge_old_audit_records' limit 1) as purge
)
select * from (
  select 'S1'  as item, 'دوال SECURITY DEFINER متاحة للمستخدم (authenticated)' as metric, count(*)::text as value from sd_auth
  union all select 'S1w', 'منهم بيكتبوا على جدول', count(*)::text from sd_write
  union all select 'S1a', 'منهم متاحة لـ anon كمان', count(*)::text from sd_auth where anon_exec
  union all select 'S2',  'definer متاحة وفيها صفر إشارة لـ auth.uid() (تخطي الهوية)', count(*)::text from sd_nouid
  union all select 'S3a', 'user_permission_matrix متاحة للمستخدم', case when (select ppm from body) is null then 'MISSING' when exists (select 1 from sd_auth where proname='user_permission_matrix') then '1' else '0' end
  union all select 'S3b', 'user_permission_matrix فيها فحص مستدعٍ (1 = فيها فحص — كل ما زاد أأمن)', case when (select ppm from body) ~* 'w2_can_read_permission_data|auth\.uid\(\)' then '1' else '0' end
  union all select 'S3c', 'مسارات مصفوفة الصلاحيات المكشوفة بلا فحص (كل ما قل أأمن)', (
     select count(*)::text from f
     where proname in ('user_permission_matrix','get_permission_matrix','compute_permission_matrix')
       and auth_exec and def !~* 'PERMISSION_DENIED|PERMISSION_SCOPE_DENIED')
  union all select 'S4a', 'purge_old_audit_records متاحة للمستخدم', case when exists (select 1 from sd_auth where proname='purge_old_audit_records') then '1' else '0' end
  union all select 'S4b', 'purge_old_audit_records فيها فلتر شركة', case when (select purge from body) ~* 'tenant_id' then '1' else '0' end
  union all select 'S5a', 'invoice_items DELETE: سياسات / بلا فحص صلاحية / بلا أي بوابة', coalesce((select policies||'/'||without_perm_check||'/'||without_any_gate from target_pol where tablename='invoice_items' and cmd='DELETE'),'0/0/0')
  union all select 'S5b', 'rate_limit_config ALL: سياسات / بلا فحص صلاحية / بلا أي بوابة', coalesce((select policies||'/'||without_perm_check||'/'||without_any_gate from target_pol where tablename='rate_limit_config' and cmd='ALL'),'0/0/0')
  union all select 'S5c', 'rate_limit_config SELECT: سياسات / بلا فحص صلاحية / بلا بوابة', coalesce((select policies||'/'||without_perm_check||'/'||without_any_gate from target_pol where tablename='rate_limit_config' and cmd='SELECT'),'0/0/0')
  union all select 'S5d', 'fiscal_periods UPDATE: سياسات / بلا فحص صلاحية / بلا أي بوابة', coalesce((select policies||'/'||without_perm_check||'/'||without_any_gate from target_pol where tablename='fiscal_periods' and cmd='UPDATE'),'0/0/0')
  union all select 'S6',  'دوال بتقرا صف بلا فلتر شركة وبعدين ترمي «غير موجود» (مرشحو MS-03/MS-04)', count(*)::text
     from f where def ~* 'raise' and def ~* '(غير موجود|not found|NOT_FOUND|P0002)' and def !~* 'tenant_id'
  union all select 'S3d', 'قرّاء بيانات صلاحيات مستخدم بلا القاعدة الموحّدة (٧ مسارات، منها effective_section_permission ثلاثية الوسائط) — كل ما قل أأمن', (
     select count(*)::text from f where proname in ('user_permission_matrix','compute_permission_matrix','get_permission_matrix','effective_section_permission','effective_section_permission_full','effective_permission_item','explicit_section_deny')
       and def !~* 'w2_can_read_permission_data')
  union all select 'S8',  'كائنات مسار سجل الحالة/التدقيق في المخطط الخاص موجودة (state_log_write · state_log_trg · state_log_purge) — التنفيذ عبر المشغّل بصلاحية مالك الجدول', (
     select count(*)::text || '/3' from unnest(array['state_log_write','state_log_trg','state_log_purge']) nm
     where exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='private' and p.proname=nm))
  union all select 'S8b', 'مشغّلات سجل الحالة المثبتة على الجداول المحمية (٨ متوقعة)', (
     select count(*)::text || '/8' from pg_trigger t join pg_proc p on p.oid=t.tgfoid where p.proname='state_log_trg' and not t.tgisinternal)
  union all select 'S9', 'منح أدوار العميل على جداول لقطات الموجة ٢ (كل ما قل أأمن)', (
     select count(*)::text from (
       select c.oid from pg_class c join pg_namespace n on n.oid=c.relnamespace
       where n.nspname='private' and c.relname like 'w2\_%' and c.relkind='r'
     ) t cross join unnest(array['anon','authenticated']) r(role)
     where has_table_privilege(r.role, t.oid, 'SELECT'))
  union all select 'S3e', 'قرّاء بيانات دور/عضوية/صلاحيات مستخدم تاني متاحين للمستخدم بلا فحص (محصورة بالقياس) — كل ما قل أأمن', (
     select count(*)::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace
     where n.nspname='public' and p.prosecdef and has_function_privilege('authenticated',p.oid,'EXECUTE')
       and p.prosrc ~* 'user_roles|role_section_permissions'
       and p.prosrc !~* 'w2_can_read_permission_data|w2_can_read_tenant_permission_data|auth\.uid\(\)\s*(is not null|IS NOT NULL)')
  union all select 'P1',  'تحكم موجب: دوال العميل الأساسية لسه متاحة للمستخدم', (
     select count(*)::text || '/6' from unnest(array['get_current_tenant','has_role','check_section_permission','check_permission_item','post_document_atomic','save_invoice_with_items']) nm
     where exists (select 1 from f where proname = nm and auth_exec))
  -- المقام بيتحسب من نفس القايمة، مش رقم مكتوب. كان مكتوب '/12' والقايمة فيها
  -- ١٣ اسم، فالنتيجة كانت بتطلع '13/12' — مقام مستحيل بيخفي الفرق.
  union all select 'P2',  'تحكم موجب: الدوال المحتفظ بها (kept_internal) لسه شغالة لـ service_role', (
     select (select count(*)::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace
              where n.nspname='public'
                and p.proname = any(array['assign_new_user_role','purge_old_activity_logs','purge_orphan_activity_logs','recompute_register_balance','ensure_credit_note_posting_accounts','log_slow_query','nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription','save_user_limits','save_user_permission_changes','create_invite'])
                and has_function_privilege('service_role',p.oid,'EXECUTE'))
            || '/' ||
            (select count(*)::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace
              where n.nspname='public'
                and p.proname = any(array['assign_new_user_role','purge_old_activity_logs','purge_orphan_activity_logs','recompute_register_balance','ensure_credit_note_posting_accounts','log_slow_query','nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription','save_user_limits','save_user_permission_changes','create_invite'])))
) t order by item;
