-- H02 rollback — إزالة دالتَي المنصة. مفيش بيانات بتتلمس، ومفيش جدول بيتغير.
--
-- تبعية: H03 بتعرّف public.is_platform_owner اللي الدالتين دول بينادوها.
-- الرجوع هنا آمن مع وجود H03 (H03 مش بتعتمد على H02). العكس مش صح:
-- رولباك H03 بيرفض وهو شايف H02 مركّبة.
begin;

drop function if exists public.platform_provision_tenant_for_owner(uuid, text, text, text, int);
drop function if exists public.platform_owner_candidates(text, int);

commit;
