-- تراجع 20270102010000: رجوع القيد لتعريفه السابق (بفرع الصفر على الطرفين).
--
-- لا BEGIN/COMMIT هنا: المشغّل بيملك المعاملة.

alter table public.journal_entries drop constraint if exists valid_entry_amounts;

alter table public.journal_entries
  add constraint valid_entry_amounts check (
       (debit_amount > 0 and credit_amount = 0)
    or (credit_amount > 0 and debit_amount = 0)
    or (debit_amount = 0 and credit_amount = 0)
  );
