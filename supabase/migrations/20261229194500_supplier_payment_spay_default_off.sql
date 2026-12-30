-- 20261229194500_supplier_payment_spay_default_off
--
-- التريجر zz_doc_number_supplier_payments مركّب وبيكتب SPAY، والعمود
-- payment_number عليه DEFAULT بيكتب PAY-YYYYMMDD-NNNN من payment_seq.
-- الـdefault بيكسب دايمًا: التريجر بيقرأ القيمة اللي الـdefault حطّها، يشوفها
-- مش مطابقة لشكل ^SPAY-، ويسيبها. يعني التريجر شغال ومش بيعمل حاجة — أسوأ من
-- غيابه لأنه بيوهم إن فيه حماية.
--
-- اللي كتب التريجر كان قصده SPAY. الـdefault اللي بعده هو الغلط.
-- الـdefault بيتشال، والتريجر بيفضل، والبادئة SPAY بتتولد من العدّاد زي PAY.
--
-- آمن: supplier_payments فاضية على لايف (صفر صفوف)، فمفيش رقم قديم بيتأثر.

alter table public.supplier_payments alter column payment_number drop default;
