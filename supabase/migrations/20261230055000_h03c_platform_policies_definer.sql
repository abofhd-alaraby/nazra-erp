-- =====================================================================
-- 20261230055000_h03c_platform_policies_definer.sql
--
-- انحراف تالت من نفس النوع: سياسات الريبو على جداول المنصة أقدم من المنشورة.
--
-- الريبو (20260207003356) بيكتب الشرط بإيده:
--   EXISTS (SELECT 1 FROM public.platform_admins pa WHERE pa.user_id = auth.uid() ...)
-- جوه سياسة **على platform_admins نفسه**. Postgres بتعيد تطبيق السياسات على
-- الجدول اللي جوه الشرط → لفة لا نهائية (42P17 infinite recursion detected
-- in policy for relation "platform_admins"). وده بيوقع أي قراءة للجدول،
-- وبالتالي أي شاشة منصة.
--
-- المنشورة بتستدعي دالتين security definer مالكهم postgres:
--   is_platform_admin(auth.uid())          — 20260207003356 / جسم واحد في الريبو
--   get_platform_role(auth.uid())          — 20261209193000 (md5 مطابق للمنشورة)
-- الدالتين بتقرا platform_admins كـdefiner، فالسياسات مش بتتطبّق جواهم، ومفيش لفة.
--
-- الميجريشن ده بيعيد التلات سياسات على شكل المنشورة:
--   platform_admins    · Platform admins can view all      · SELECT · is_platform_admin(auth.uid())
--   platform_admins    · Super admins can manage           · ALL    · get_platform_role(auth.uid()) = 'super_admin'
--   platform_audit_logs· Platform admins can view audit logs· SELECT · is_platform_admin(auth.uid())
--
-- drop policy if exists ثم create — مش alter.
-- 20260207003356 ما اتلمستش (متطبّق وعنده هوية).
-- سياسة الإدخال على platform_audit_logs («Platform admins can insert audit
-- logs») **اتشالت**: كانت بتسمح للعميل يكتب سطر تدقيق بإيده — بأي admin_id
-- وأي action وأي details — يعني التدقيق كان قابل للتزوير من المتصفح.
-- الجدول بقى بيتكتب من الدوال definer بس.
--
-- الفرق الوحيد عن نص المنشورة: الدوال مكتوبة بـ`public.` — نفس الدالتين
-- بالظبط، بس مقيّدين بالschema عشان search_path المستدعي ما يقدرش يستبدلهم.
-- =====================================================================

begin;

-- 1) platform_admins — قراءة
drop policy if exists "Platform admins can view all" on public.platform_admins;
create policy "Platform admins can view all"
  on public.platform_admins
  for select
  to authenticated
  using (public.is_platform_admin(auth.uid()));

-- 2) platform_admins — إدارة (super_admin بس)
drop policy if exists "Super admins can manage" on public.platform_admins;
create policy "Super admins can manage"
  on public.platform_admins
  for all
  to authenticated
  using (public.get_platform_role(auth.uid()) = 'super_admin')
  with check (public.get_platform_role(auth.uid()) = 'super_admin');

-- 3) platform_audit_logs — قراءة
drop policy if exists "Platform admins can view audit logs" on public.platform_audit_logs;
create policy "Platform admins can view audit logs"
  on public.platform_audit_logs
  for select
  to authenticated
  using (public.is_platform_admin(auth.uid()));

-- 3ب) قفل مدخل التدقيق: العميل ما يكتبش فيه
drop policy if exists "Platform admins can insert audit logs" on public.platform_audit_logs;
revoke insert, update, delete on public.platform_audit_logs from authenticated, anon;

-- 4) حراسة: مفيش سياسة على platform_admins بتستعلم من platform_admins،
--    وplatform_tenant_sessions لسه بصفر سياسات (مقصود — الدوال definer بس
--    اللي بتلمسها).
do $chk$
declare
  _bad text;
  _n   int;
begin
  select string_agg(p.polname, ', ') into _bad
    from pg_policy p
    join pg_class c on c.oid = p.polrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relname = 'platform_admins'
     and (pg_get_expr(p.polqual, p.polrelid) ilike '%platform_admins%'
          or pg_get_expr(p.polwithcheck, p.polrelid) ilike '%platform_admins%');
  if _bad is not null then
    raise exception 'POLICY_SELF_REFERENCE: سياسة على platform_admins بتستعلم منه: %', _bad;
  end if;

  select count(*) into _n
    from pg_policy p
    join pg_class c on c.oid = p.polrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'platform_tenant_sessions';
  if _n <> 0 then
    raise exception 'platform_tenant_sessions لازم تفضل بصفر سياسات — لقيت %', _n;
  end if;

  select count(*) into _n
    from pg_policy p
    join pg_class c on c.oid = p.polrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'platform_audit_logs'
     and p.polcmd in ('a', 'w', 'd');   -- insert/update/delete
  if _n <> 0 then
    raise exception 'platform_audit_logs لازم تبقى قراءة بس من العميل — لقيت % سياسة كتابة', _n;
  end if;
end $chk$;

commit;
