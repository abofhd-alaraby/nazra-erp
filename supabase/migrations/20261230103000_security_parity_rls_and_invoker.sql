-- 20261230103000_security_parity_rls_and_invoker
-- فرقين أمنيين بين الشغّالة والبناء (اتقاسوا ٣٠ ديسمبر):
--   1) public.money_gate_baseline: RLS مفعّل على الشغّالة ومقفول في البناء.
--      الشغّالة عندها صف واحد وسياسة قراءة واحدة (money_gate_baseline_read · SELECT · authenticated · using true).
--   2) public.v_invoice_totals_exceptions: الشغّالة عليها security_invoker=true
--      والبناء من غيرها — يعني الڤيو بيقرأ بصلاحية المالك مش بصلاحية القارئ.

-- ١) RLS على money_gate_baseline
do $rls$
begin
  if to_regclass('public.money_gate_baseline') is not null then
    execute 'alter table public.money_gate_baseline enable row level security';

    -- السياسة موجودة في الريبو من ميجريشن سابقة؛ الحارس ده للقواعد اللي اتبنت
    -- قبلها. من غيرها، تفعيل RLS على جدول بلا أي سياسة بيقفل القراءة تمامًا.
    if not exists (
      select 1 from pg_policies
       where schemaname = 'public'
         and tablename = 'money_gate_baseline'
         and policyname = 'money_gate_baseline_read'
    ) then
      execute 'create policy money_gate_baseline_read on public.money_gate_baseline for select to authenticated using (true)';
    end if;
  end if;
end
$rls$;

-- ٢) security_invoker على الڤيو
do $inv$
begin
  if to_regclass('public.v_invoice_totals_exceptions') is not null then
    execute 'alter view public.v_invoice_totals_exceptions set (security_invoker = true)';
  end if;
end
$inv$;
