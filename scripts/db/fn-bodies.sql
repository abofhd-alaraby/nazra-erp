-- قراءة أجسام الدوال من المنشورة — الحارس كان بيقارن أعمدة بس، والأجسام هي اللي فيها العيوب.
-- بيتشغّل من محرر SQL في لوحة Supabase، والنتيجة خلية واحدة (JSON) تتنسخ زي ما هي.
--
-- المفتاح: schema.name(أنواع الوسائط) — أسماء الوسائط مش جزء من هوية الدالة في Postgres،
--         فتغيير اسم وسيط CREATE OR REPLACE عادي ومش انحراف.
-- القيمة: md5(prosrc) للجسم بالحرف، وmd5 تاني (canon) بيضيف prosecdef + provolatile +
--         proconfig + نوع الإرجاع، لأن جسم متطابق بصلاحية أو search_path مختلف = انحراف أمني
--         ماسك الجسم لوحده بيخفيه.
-- ملاحظة: الـcoalesce مش تفصيلة — من غيره كل دالة بلا وسائط بتطلع key = null.
set search_path='';
select json_agg(json_build_object(
         'key', n.nspname || '.' || p.proname || '(' ||
                coalesce((select string_agg(t, ',' order by t)
                            from unnest(p.proargtypes::oid[]) with ordinality u(t_oid, ord)
                            join lateral (select format_type(u.t_oid, null) as t) f on true), '') || ')',
         'body_md5', md5(p.prosrc),
         'body_len', length(p.prosrc),
         'canon_md5', md5(
            p.prosrc || '|' || p.prosecdef::text || '|' || p.provolatile::text || '|' ||
            coalesce((select string_agg(c, ',' order by c) from unnest(p.proconfig) c), '') || '|' ||
            pg_get_function_result(p.oid)),
         'security_definer', p.prosecdef,
         'config', coalesce(array_to_string(p.proconfig, ','), '')
       ) order by n.nspname, p.proname)::text
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public', 'private')
  and p.prokind = 'f';
