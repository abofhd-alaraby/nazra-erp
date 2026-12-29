-- 20261229213000_correction_batches
--
-- التصحيح المالي بيتعرّف ببصمة نطاقه، مش بوصفه. والقيد اللي بيمنع التكرار
-- لازم يكون في القاعدة، مش في الكود: فحص في الكود بيتخطاه التزامن، والقيد لأ.
--
-- الجدول ده بيسجل كل دفعة تصحيح ببصمة قايمة القيود اللي اتعالجت:
--   batch_key = '<batch_ref>:<sha256(sorted ids)>'  وPRIMARY KEY عليه.
-- محاولتين متزامنتين لنفس النطاق: واحدة بتدخل، والتانية بتاخد unique_violation.
-- مرجع تاني لنفس القيود: نفس البصمة → مرفوض. مرجع واحد لقيود مختلفة: بصمة
-- مختلفة → مسموح، وده صح لأنه تصحيح تاني لنطاق تاني.

create table if not exists public.correction_batches (
  batch_key   text primary key,
  batch_ref   text not null,
  ids_sha256  text not null,
  source_type text not null default 'credit_note',
  account_from text not null,
  account_to   text not null,
  journal_ids uuid[] not null,
  total_amount numeric(15,2) not null,
  tenant_count int not null,
  created_at  timestamptz not null default now(),
  created_by  text not null default current_user
);

comment on table public.correction_batches is
  'دفعات التصحيح المالي. المفتاح بصمة نطاق (batch_ref + sha256 للـids المرتبة). القيد الفريد هو اللي بيمنع التكرار، مش فحص في الكود.';

alter table public.correction_batches enable row level security;
revoke all on public.correction_batches from anon, authenticated;
