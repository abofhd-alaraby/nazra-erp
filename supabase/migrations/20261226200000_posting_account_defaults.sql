-- 20261226200000_posting_account_defaults.sql
--
-- الغرض: تسوية أكواد الترحيل القياسية مع شجرة الحسابات، بلا كود حرفي مكتوب في كل دالة.
--
-- الحالة المقيسة قبل الترحيل:
--   · public.posting_account_map قائم (tenant_id NOT NULL) وفيه ١٠ صفوف لمستأجر واحد.
--   · public.resolve_posting_account(uuid,text) قائم، لكن بحثه صف المستأجر وحده — بلا احتياطي.
--   · شجرة الحسابات المزروعة ٢٩ حسابًا بأكواد رقمية، وكلها tenant_id = NULL ما عدا 1250 و1290.
--   · دوال على main تستخدم أكوادًا حرفية (AR · REVENUE · BANK · CASH) لا وجود لها في الشجرة.
--   · مستأجر جديد لا يحصل على صفوف الخريطة ⇒ الترحيل يفشل بـ«لم يتم العثور على الحساب».
--
-- الأثر:
--   ١) resolve_posting_account يبحث: صف المستأجر ← شجرة المستأجر بالكود ← الشجرة العامة (tenant_id IS NULL) ← NULL.
--   ٢) provision_posting_accounts(_tenant_id): يزرع صفوف الخريطة القياسية للمستأجر من الشجرة العامة، idempotent.
--   ٣) تريجر AFTER INSERT على public.tenants ينادي التزويد — على نمط trg_tenants_seed_fiscal_periods القائم.
--   ٤) المستأجرون الموجودون قبل الترحيل بيتزوّدوا مرة واحدة في نفس الترحيل (idempotent، بلا مسح أو تغيير صف قائم)،
--      فالنشر يشتغل سواء كانت الخريطة على المنشورة فاضية أو مملوءة. أي صف قائم بيفضل زي ما هو.
--      والتزويد بيفضّل حساب المستأجر بكود المفتاح الحرفي (AR · BANK · CASH) قبل الحل الرقمي،
--      فالمستأجر اللي عنده حساباته الحرفية ما بتتغيّرش عليه، والتزويد بيمس اللي معندوش.
-- لا تغيير في بنية posting_account_map، ولا لمس لأي دالة موجودة.
--
-- المفاتيح المزروعة وأكوادها العامة: AR→1130 · REVENUE→4100 · BANK→1120 · CASH→1110 ·
--   AP→2110 · VAT_PAYABLE→2120 · COGS→5100 · EXPENSE_DEFAULT→5900.
--   SALES_DISCOUNT و SALES_RETURNS لم يُزرعا: لا كود عام واضح لهما في الشجرة المزروعة، ويأتيان من خريطة المستأجر.
--
-- Rollback: out of scope for this review.

BEGIN;

CREATE OR REPLACE FUNCTION public.resolve_posting_account(_tenant_id uuid, _posting_key text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  select coalesce(
    (select m.account_id from public.posting_account_map m
      where m.tenant_id = _tenant_id and m.posting_key = _posting_key limit 1),
    (select c.id from public.chart_of_accounts c
      where c.tenant_id = _tenant_id and c.code = _posting_key limit 1),
    (select c.id from public.chart_of_accounts c
      where c.tenant_id is null and c.code = _posting_key limit 1)
  );
$function$;

REVOKE ALL ON FUNCTION public.resolve_posting_account(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_posting_account(uuid, text) TO postgres;
GRANT EXECUTE ON FUNCTION public.resolve_posting_account(uuid, text) TO service_role;

CREATE OR REPLACE FUNCTION public.provision_posting_accounts(_tenant_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_n integer := 0;
  v_ins integer;
  v_acct uuid;
  r record;
begin
  -- الحل بيمر على resolve_posting_account: خريطة ← شجرة المستأجر بالكود ← الشجرة العامة بالكود.
  -- يعني مستأجر عنده حسابه الخاص بالكود ياخده هو، واللي معندوش ياخد العام.
  for r in
    select k.posting_key, k.code
      from (values ('AR','1130'), ('REVENUE','4100'), ('BANK','1120'), ('CASH','1110'),
                   ('AP','2110'), ('VAT_PAYABLE','2120'), ('COGS','5100'), ('EXPENSE_DEFAULT','5900')
           ) as k(posting_key, code)
  loop
    -- الأولوية: حساب المستأجر نفسه بكود المفتاح الحرفي (AR · BANK · CASH …) لو موجود،
    -- بعد كده الحل القياسي بالكود الرقمي (شجرة المستأجر ثم الشجرة العامة).
    select id into v_acct from public.chart_of_accounts
      where tenant_id = _tenant_id and code = r.posting_key limit 1;
    v_acct := coalesce(v_acct, public.resolve_posting_account(_tenant_id, r.code));
    continue when v_acct is null;
    insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
    values (_tenant_id, r.posting_key, v_acct, 'seeded from the chart by code ' || r.code)
    on conflict (tenant_id, posting_key) do nothing;
    get diagnostics v_ins = row_count;
    v_n := v_n + v_ins;
  end loop;
  return v_n;
end
$function$;

REVOKE ALL ON FUNCTION public.provision_posting_accounts(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.provision_posting_accounts(uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.provision_posting_accounts(uuid) TO service_role;

CREATE OR REPLACE FUNCTION private.tenants_seed_posting_accounts()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  perform public.provision_posting_accounts(NEW.id);
  return NEW;
end
$function$;

DROP TRIGGER IF EXISTS trg_tenants_seed_posting_accounts ON public.tenants;
CREATE TRIGGER trg_tenants_seed_posting_accounts
  AFTER INSERT ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION private.tenants_seed_posting_accounts();

-- المستأجرون الموجودون قبل الترحيل: التزويد بيتنادى ليهم مرة واحدة، idempotent،
-- وما بيمسحش ولا بيغيّر صفًا موجودًا (on conflict do nothing).
DO $$
declare t record;
begin
  for t in select id from public.tenants loop
    perform public.provision_posting_accounts(t.id);
  end loop;
end $$;

COMMIT;
