-- 20261229174500_posting_map_health_classified
--
-- `posting_map_health` بترجّع كل حاجة مش متظبطة في تصنيف واحد. فيه منها عيوب
-- حقيقية (زي VAT_PAYABLE اللي كان ناقص)، وفيه منها سلوك مقصود ومسجّل (زي
-- SALES_RETURNS وREVENUE على نفس الحساب 4100). لما الاتنين يطلعوا بنفس الشكل،
-- يا إما العيب الحقيقي بيتخفي وسط المقصود، يا إما المقصود بيتصلّح بالغلط.
-- استثناء مخفي = عيب بيتقفل بعيب تاني.
--
-- فالتصنيف بقى من سجل، مش من كود:
--   DEFECT            مفيش له تفسير → بيوقف.
--   PENDING_DECISION  سلوك مقصود ومسجّل، ومعاه مرجع القرار → بيتطبع، مش بيوقف.
--
-- اللي بيحدد التصنيف هو وجود صف مفتوح في `posting_map_decision_register`،
-- مطابق على (problem, posting_key) بالظبط. صف واحد في السجل بيغطي مشكلة واحدة
-- على مفتاح واحد؛ مش بيغطي أي مشكلة تانية على نفس المفتاح ولا نفس المشكلة على
-- مفتاح تاني. لو الصف اتقفل، المشكلة بترجع DEFECT تاني.
--
-- `posting_map_health` نفسها متلمستش — تعريفها زي ما هو على لايف. التصنيف
-- دالة جديدة فوقها.

create table if not exists public.posting_map_decision_register (
  id           uuid primary key default gen_random_uuid(),
  problem      text not null,
  posting_key  text not null,
  decision_ref text not null,
  summary      text not null,
  status       text not null default 'open' check (status in ('open','resolved')),
  decided_by   text,
  decided_at   timestamptz,
  created_at   timestamptz not null default now(),
  unique (problem, posting_key)
);

comment on table public.posting_map_decision_register is
  'سلوك مقصود ومسجّل في خريطة الحسابات. كل صف بيحوّل مشكلة واحدة على مفتاح واحد من DEFECT لـPENDING_DECISION، بشرط إنه مفتوح.';

alter table public.posting_map_decision_register enable row level security;
-- مفيش سياسات: القراءة والكتابة للـservice_role بس.

create or replace function public.posting_map_health_classified(_tenant_id uuid)
returns table(severity text, problem text, posting_key text, detail text, decision_ref text)
language sql
stable
security definer
set search_path to 'public'
as $function$
  with raw as (
    select * from public.posting_map_health(_tenant_id)
  ),
  matched as (
    select r.problem, r.posting_key, r.detail, d.decision_ref
    from raw r
    left join public.posting_map_decision_register d
      on d.status = 'open'
     and d.problem = r.problem
     and d.posting_key = r.posting_key
  )
  select case when m.decision_ref is null then 'DEFECT' else 'PENDING_DECISION' end,
         m.problem, m.posting_key, m.detail, m.decision_ref
  from matched m
  order by 1, 2, 3;
$function$;

create or replace function public.posting_map_health_gate(_tenant_id uuid)
returns table(severity text, problem text, posting_key text, detail text, decision_ref text)
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  _defects text;
begin
  select string_agg(h.problem || ':' || h.posting_key, ', ' order by h.posting_key)
    into _defects
  from public.posting_map_health_classified(_tenant_id) h
  where h.severity = 'DEFECT';

  if _defects is not null then
    raise exception 'posting_map_health: DEFECT على المستأجر % — %', _tenant_id, _defects
      using errcode = 'check_violation';
  end if;

  return query
    select h.severity, h.problem, h.posting_key, h.detail, h.decision_ref
    from public.posting_map_health_classified(_tenant_id) h;
end;
$function$;

revoke all on function public.posting_map_health_classified(uuid) from public;
revoke all on function public.posting_map_health_gate(uuid) from public;

-- القرار المسجّل الوحيد لحد دلوقتي: 236ب.
-- SALES_RETURNS وREVENUE على نفس الحساب 4100 — سلوك مقصود، مش عيب.
-- القرار نفسه لسه عند محمد؛ الصف مفتوح وdecided_by فاضي لحد ما يرد.
insert into public.posting_map_decision_register (problem, posting_key, decision_ref, summary)
values (
  'DUPLICATE_ACCOUNT',
  'REVENUE+SALES_RETURNS',
  'NAZRA-DEC-236B',
  'SALES_RETURNS وREVENUE على نفس الحساب 4100. سلوك مقصود ومسجّل (بند 236ب في سجل العيوب). القرار النهائي عند محمد — الصف مفتوح، decided_by فاضي.'
)
on conflict (problem, posting_key) do nothing;
