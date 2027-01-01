-- 20270102010000 · سطر قيد بلا مبلغ: القيد بيسمح بالصفر على الطرفين
--
-- العيب: القيد الحالي فيه فرع صريح ((debit_amount = 0) AND (credit_amount = 0))
-- يعني الصفر على الطرفين مطابق مش مرفوض، وNULL بيمرّ لأن NULL مش false.
--
-- الإصلاح: القيد بيشتغل على القيمة بعد التطبيع (coalesce(…, 0))، والعمودين
-- بيفضلوا nullable — كتّاب حقيقيين بيكتبوا null في الطرف المقابل، ومنهم
-- nz_post_credit_note_inventory اللي بتكتب (round(v,2), null) و(null, round(v,2)).
--
-- المقبول: (500, NULL) · (NULL, 250) · (500, 0) · (0, 250)
-- المرفوض: (0, 0) · (NULL, NULL) · (0, NULL) · (NULL, 0) · أي قيمة سالبة
--
-- لا BEGIN/COMMIT هنا: الرانر بيملك المعاملة.

alter table public.journal_entries drop constraint if exists valid_entry_amounts;

alter table public.journal_entries
  add constraint valid_entry_amounts check (
        coalesce(debit_amount, 0) >= 0
    and coalesce(credit_amount, 0) >= 0
    and (coalesce(debit_amount, 0) > 0 or coalesce(credit_amount, 0) > 0)
  );
