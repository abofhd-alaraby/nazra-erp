-- 20261229020000_document_posting_log_client_write.sql
-- ============================================================================
-- سبب الملف: `document_posting_log` على المنشورة عنده سياسة قراءة واحدة بعزل
-- شركة، وسياسة إدراج واحدة permissive بـ`true`، ومفيش أي restrictive على
-- الكتابة. الحماية الوحيدة هي الصلاحية: `authenticated` معاه `SELECT` بس.
--
-- **وده دفاع متقدم، مش إصلاح ثغرة حيّة.** القياس على المنشورة: `authenticated`
-- معاه `SELECT` وبس، فمفيش مسار كتابة من العميل النهاردة. الحزمة بتقفل السطر
-- اللي حد هيكتبه بعد شهر لو صلاحية اتضافت لأي سبب.
--
-- والمشكلة لو اتفتحت مش عزل — المشكلة دليل. سجل الترحيل هو اللي بيتحاكم عليه
-- وقت المطابقة؛ لو حد يقدر يزرع فيه سطر «رحّلت» مش حقيقي، كل رقم بعده مش دليل.
--
-- ثلاث نقاط تصميم:
-- · `truncate` مش مغطى بالسياسات خالص — `create policy` مبتنطبقش عليه، ده
--   صلاحية بس. فالسحب بيشيله، والسياسة مش هتوقفه لو رجع.
-- · السياسات `to public` مش `to authenticated, anon`: السطر المستقبلي ممكن يكون
--   دور جديد مش `grant` لدور قديم.
-- · `for all` مش مستخدم عن قصد: هيمنع الـSELECT اللي معاهم دلوقتي.
--
-- مش بيمنع دالة الترحيل: الـsecurity definer بيشتغل بصلاحية المالك، والمالك
-- بيتخطى RLS، وservice_role معاه bypassrls.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

-- شبكة أمان: السياسات مش بتشتغل غير مع RLS مفعّلة.
alter table public.document_posting_log enable row level security;

-- سحب كل مسار كتابة، مش التلاتة المشهورة بس. `truncate` بيفضّي السجل كله
-- والتلات سياسات مش هتوقفه — ده صلاحية مش سياسة.
revoke insert, update, delete, truncate, trigger, references
  on public.document_posting_log from authenticated, anon;
grant select on public.document_posting_log to authenticated;

drop policy if exists dpl_no_client_insert on public.document_posting_log;
create policy dpl_no_client_insert on public.document_posting_log
  as restrictive for insert to public with check (false);

drop policy if exists dpl_no_client_update on public.document_posting_log;
create policy dpl_no_client_update on public.document_posting_log
  as restrictive for update to public using (false);

drop policy if exists dpl_no_client_delete on public.document_posting_log;
create policy dpl_no_client_delete on public.document_posting_log
  as restrictive for delete to public using (false);

-- الفحص: يقيس اللي بيفرق — الصلاحيات مقفولة، والتلات سياسات موجودة،
-- restrictive، وبتغطي public. بيرمي لو حاجة ناقصة.
do $probe$
declare
  _missing text;
  _pols int;
  _open text;
begin
  if not (select relrowsecurity from pg_class where oid = 'public.document_posting_log'::regclass) then
    raise exception 'DPL_PROBE_FAILED: RLS مش مفعّلة على document_posting_log';
  end if;

  select string_agg(r||':'||p, ', ') into _open
    from unnest(array['authenticated','anon']) r
    cross join unnest(array['INSERT','UPDATE','DELETE','TRUNCATE']) p
   where to_regrole(r) is not null
     and has_table_privilege(r, 'public.document_posting_log', p);
  if _open is not null then
    raise exception 'DPL_PROBE_FAILED: صلاحية كتابة لسه مفتوحة — %', _open;
  end if;

  select count(*) into _pols
    from pg_policy
   where polrelid = 'public.document_posting_log'::regclass
     and polname in ('dpl_no_client_insert','dpl_no_client_update','dpl_no_client_delete')
     and not polpermissive
     and 0 = any(polroles);
  if _pols <> 3 then
    raise exception 'DPL_PROBE_FAILED: المتوقع 3 سياسات restrictive لـpublic، الموجود %', _pols;
  end if;

  -- السياسة موجودة ≠ السياسة بتطرح. restrictive بـusing (true) بتعدّي أي فحص
  -- وجود وبتطرح صفر. بنقيس التعبير نفسه.
  select string_agg(x.polname || ' (' || x.polcmd || ')', ', ') into _missing
    from (
      select polname, polcmd::text polcmd,
             case when polcmd = 'a' then pg_get_expr(polwithcheck, polrelid)
                  else pg_get_expr(polqual, polrelid) end as expr
        from pg_policy
       where polrelid = 'public.document_posting_log'::regclass
         and polname in ('dpl_no_client_insert','dpl_no_client_update','dpl_no_client_delete')
    ) x
   where coalesce(x.expr, '') <> 'false';
  if _missing is not null then
    raise exception 'DPL_PROBE_FAILED: سياسة موجودة وتعبيرها مش false — %', _missing;
  end if;

  select string_agg(n, ', ') into _missing
    from unnest(array['dpl_no_client_insert','dpl_no_client_update','dpl_no_client_delete']) n
   where not exists (select 1 from pg_policy p
                      where p.polrelid = 'public.document_posting_log'::regclass and p.polname = n);
  if _missing is not null then
    raise exception 'DPL_PROBE_FAILED: سياسات ناقصة — %', _missing;
  end if;

  raise notice 'document_posting_log: 3 سياسات restrictive لـpublic · صلاحيات الكتابة مقفولة لـauthenticated وanon';
end
$probe$;
