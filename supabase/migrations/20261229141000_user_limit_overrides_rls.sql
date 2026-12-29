-- 20261229141000_user_limit_overrides_rls.sql
-- ============================================================================
-- سبب الملف: `public.user_limit_overrides` على المنشورة محمي (RLS مفعّلة،
-- سياستان، anon بلا أي صلاحية، صفر صفوف) — لكن ميجريشن الريبو
-- 20261209125000_repo_sync_00_tables.sql بتعمل الجدول من غير RLS ومن غير
-- سياسات. مقاس على بناء نضيف من الريبو (324/324): relrowsecurity = false،
-- صفر سياسات، وauthenticated عنده SELECT/INSERT/UPDATE/DELETE على الجدول.
-- يعني أي تثبيت من الريبو بيطلع الجدول مكشوف لكل مستخدم مسجّل في كل الشركات.
--
-- الفرق عن المنشورة مقصود في نقطة واحدة: سياسة القراءة هنا فيها شرط المستأجر
-- (tenant_id = get_current_tenant()). سياسة المنشورة بتقرأ بلا شرط شركة، وده
-- تسريب بين الشركات في منصة متعددة المستأجرين — نفس العيب اتسجل على جداول تانية.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

alter table public.user_limit_overrides enable row level security;

-- anon: صفر صلاحية. الجدول ده إعدادات داخلية مش بيانات بوابة.
revoke all on public.user_limit_overrides from anon;

-- authenticated: المنح يفضل (الكتابة محتاجة المنحة + السياسة)، والقراءة مقيّدة بالسياسة.
grant select, insert, update, delete on public.user_limit_overrides to authenticated;

drop policy if exists ulo_select_own_or_admin on public.user_limit_overrides;
create policy ulo_select_own_or_admin on public.user_limit_overrides
  for select to authenticated
  using (
    tenant_id = get_current_tenant()
    and (user_id = auth.uid() or has_role(auth.uid(), 'admin'::app_role))
  );

drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides
  for all to authenticated
  using (tenant_id = get_current_tenant() and has_role(auth.uid(), 'admin'::app_role))
  with check (tenant_id = get_current_tenant() and has_role(auth.uid(), 'admin'::app_role));

-- فحص: الجدول محمي، سياستان، وanon بلا صلاحية.
do $probe$
declare _rls boolean; _pols int; _anon boolean;
begin
  select relrowsecurity into _rls from pg_class where oid = 'public.user_limit_overrides'::regclass;
  select count(*) into _pols from pg_policy where polrelid = 'public.user_limit_overrides'::regclass;
  _anon := has_table_privilege('anon', 'public.user_limit_overrides', 'SELECT')
        or has_table_privilege('anon', 'public.user_limit_overrides', 'INSERT')
        or has_table_privilege('anon', 'public.user_limit_overrides', 'UPDATE')
        or has_table_privilege('anon', 'public.user_limit_overrides', 'DELETE');

  if not _rls then
    raise exception 'ULO_RLS_PROBE: RLS لسه مطفي';
  end if;
  if _pols < 2 then
    raise exception 'ULO_RLS_PROBE: عدد السياسات % — متوقع 2 على الأقل', _pols;
  end if;
  if _anon then
    raise exception 'ULO_RLS_PROBE: anon لسه عنده صلاحية على الجدول';
  end if;
  raise notice 'user_limit_overrides: RLS مفعّلة · % سياسات · anon بلا صلاحية', _pols;
end $probe$;
