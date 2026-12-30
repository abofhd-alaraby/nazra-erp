# حدود قياس الصلاحيات: النص الجاهز لقسم «الحدود» في `PERMISSIONS_branchA.md`

**القاعدة:** `postgres` (المنشورة) · **التاريخ:** 2026-12-30 · **كل رقم تحته استعلامه.**

جدول grants بيقول **مين عنده امتياز مباشر على كائن**. مش بيقول **مين يقدر يوصل للكائن**. تلات أسباب،
كل واحدة مقاسة على القاعدة المنشورة.

## ١) دوال `SECURITY DEFINER` بتتجاوز الـgrants والـRLS مع بعض

| الرقم | إيه هو |
|---|---|
| 310 | دوال في `public` |
| 264 | منها `SECURITY DEFINER` |
| 121 | منها `authenticated` عنده `EXECUTE` عليها صراحة |
| 2 | كمان في `private` (من 21 دالة definer هناك) |
| **123** | **إجمالي الدوال اللي دور العميل يقدر يناديها** |
| 0 | منها ممنوحة لـ`anon` |
| 0 | منها بـ`EXECUTE` افتراضي لـ`PUBLIC` (`proacl is null`) |
| 0 | منها بـ`=X` صريح لـ`PUBLIC` |

```sql
with f as (
  select n.nspname, p.proacl, p.prosecdef
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','private'))
select nspname,
       count(*)                                                                    as total,
       count(*) filter (where prosecdef)                                           as secdef,
       count(*) filter (where prosecdef and proacl is null)                        as secdef_default_public,
       count(*) filter (where prosecdef and proacl is not null
              and exists (select 1 from unnest(proacl) a
                          where a::text like 'authenticated=X%'))                  as secdef_auth,
       count(*) filter (where prosecdef and proacl is not null
              and exists (select 1 from unnest(proacl) a
                          where a::text like 'anon=X%'))                           as secdef_anon
from f group by 1 order by 1;
```

**ليه ده حد:** الدالة الـdefiner بتشتغل بصلاحية مالكها. المالك `postgres` لكل الـ310 دالة وكل الـ147
علاقة في `public`، و`postgres` عنده `rolbypassrls = t`، و`force row level security` = **0** على كل
جداول `public`. يعني الدالة بتقرا وتكتب الجداول **بغض النظر** عن grants المستدعي و**بغض النظر** عن
الـ831 policy. جدول grants على مستوى الجدول مش هيوريك الوصول ده.

**والوصول ده مقاس، مش نظري:** على الأقل **8** دوال من الـ123 بتقرا جدول `authenticated` **مش عنده**
`SELECT` عليه:

| الدالة | الجدول |
|---|---|
| `public.save_user_permission_changes` | `permission_catalog` |
| `public.user_permission_matrix` | `role_section_baseline` |
| `public.effective_section_permission_full` | `role_section_baseline` |
| `public.effective_permission_item` | `role_permission_items` |
| `public.nz_assert_invoice_totals` | `posting_policy_activation` |
| `public.ensure_logistics_posting_accounts` | `posting_account_map` |
| `public.nz_posting_account_snapshot` | `posting_account_map` |
| `public.posting_map_health` | `posting_account_map` |

الاستعلام اللي طلّعهم (بحث نصّي على `prosrc` + فحص `has_table_privilege`):

```sql
with f as (
  select n.nspname, p.proname, p.prosrc
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public','private') and p.prosecdef
    and exists (select 1 from unnest(p.proacl) a
                where a::text like 'authenticated=X%')),
refs as (
  select f.nspname, f.proname, m[1] as tbl
  from f, regexp_matches(f.prosrc,
        '(?i)(?:from|join|into|update)[[:space:]]+(?:public\.)?([a-z_][a-z0-9_]*)','g') m),
t as (
  select r.nspname, r.proname, r.tbl, c.oid
  from refs r
  join pg_class c on c.relname = r.tbl
  join pg_namespace n2 on n2.oid = c.relnamespace and n2.nspname = 'public'
  where c.relkind = 'r')
select nspname||'.'||proname as func, tbl,
       has_table_privilege('authenticated', oid, 'SELECT') as auth_select
from t
where not has_table_privilege('authenticated', oid, 'SELECT')
order by 1;
```

**حد على الرقم ده:** 8 = **حد أدنى**. العدّ ببحث نصّي (regex) على `prosrc`، فمش شايف الـSQL الديناميكي
ولا النداءات غير المباشرة. الرقم الحقيقي أكبر من أو يساوي 8.

## ٢) الامتيازات على مستوى العمود: 6 أعمدة، ومفيش قيد فعلي

6 أعمدة بس في القاعدة كلها عندها `attacl`:

```sql
select n.nspname||'.'||c.relname||'.'||a.attname as col, a.attacl
from pg_attribute a
join pg_class c on c.oid = a.attrelid
join pg_namespace n on n.oid = c.relnamespace
where a.attacl is not null and n.nspname in ('public','private')
order by 1;
```

النتيجة: كلها `public.user_2fa_settings` (`id · user_id · is_enabled · created_at · enabled_at ·
last_used_at`) وكلها `authenticated=r/postgres`.

**بس دي مش قيد:** نفس الجدول عنده grant على مستوى الجدول لـ`authenticated` = `arwdxtm` (يعني `SELECT`
و`INSERT` كاملين). فالامتيازات العمودية **زائدة** عن الـgrant الجدولي، مش مقيّدة بيه:

```sql
select has_table_privilege('authenticated','public.user_2fa_settings','SELECT') as sel,
       has_table_privilege('authenticated','public.user_2fa_settings','INSERT') as ins,
       (select array_to_string(relacl,' ') from pg_class
        where oid = 'public.user_2fa_settings'::regclass) as acl;
```

**الحد منهجي مش واقعي:** لو اتعمل قيد على مستوى العمود في المستقبل، جدول grants اللي بيعدّ امتيازات
الجداول مش هيبان فيه. النهارده مفيش قيد كده، والرقم اللي بيثبته هو 6 أعمدة بصفر قيد.

## ٣) `service_role` مش خاضع للـRLS

```sql
select rolname, rolsuper, rolbypassrls, rolcanlogin
from pg_roles
where rolname in ('service_role','authenticated','anon','postgres','supabase_admin')
order by 1;
```

| الدور | `rolsuper` | `rolbypassrls` | `rolcanlogin` |
|---|---|---|---|
| `anon` | f | f | f |
| `authenticated` | f | f | f |
| `postgres` | f | **t** | t |
| `service_role` | f | **t** | f |
| `supabase_admin` | **t** | t | t |

الـ**831** policy على **117** جدول **مش بتقيّد** `service_role` ولا `postgres` ولا `supabase_admin`.
أي جدول بيقول «الدور الفلاني عنده policy كذا» مش بيقول أي حاجة عن التلاتة دول.

## ٤) اللي **مغطّى** فعلًا، عشان الحد يبان

- **125 من 125** جدول في `public` عندهم `relacl` صريح، و**0** معتمد على default ACL. يعني امتيازات
  الجداول في الجدول مكتملة للجداول الـ125: مفيش امتياز موروث من `pg_default_acl` مش باين.
- **117** جدول عليهم RLS بـ**831** policy. الجداول الـ8 الباقية بدون RLS، وده مقاس مش مفترض.
- **0** جدول بـ`force row level security`، فالمالك (`postgres`) بيتجاوز الـRLS على كل جدول.

**الخلاصة اللي القسم لازم يقولها:** جدول grants بيوصف الوصول المباشر للـ125 جدول بدقة. اللي **مش**
بيوصفه: الـ**123** دالة definer (وفيها 8 على الأقل بتوصل جداول ممنوعة على المستدعي)، والأدوار التلاتة
اللي بتتجاوز RLS. القياس ده على القاعدة المنشورة (`postgres`) بتاريخ 2026-12-30، مش على شجرة الفرع.
