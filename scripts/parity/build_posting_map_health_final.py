#!/usr/bin/env python3
"""بوابة القيم المسموحة في posting_map_health مربوطة بالحالة النهائية.

المنشورة (ومعاها المستودع) بتعرّف 14 مفتاح في expected. الميجريشن
20261231000200 بيوسّع قيد posting_account_map_key_chk لـ15 (PURCHASE_DISCOUNT).
الـ15 مقاسة من القيد نفسه (regexp_matches على pg_get_constraintdef) = 14 قبل + 1.
private.provision_tenant_core بيزرع **5** وبيشترط count(*) >= 5 — مش 15.
والدالة بـ14 — فالمفتاح الخمستاشر بيتزرع ومش بيتفحص (لا MISSING_KEY ولا
INELIGIBLE_ACCOUNT).

المخرج: ميجريشن يعيد تعريف الدالة بنص المنشورة بالحرف + المفتاح الخمستاشر،
وrollback يرجّع نص المنشورة بـ14.

نوع الحساب المتوقع لـPURCHASE_DISCOUNT = revenue، مأخوذ من
20260506052159_dc3c82bf-f73d-456c-9fbd-24c3ff121460.sql:22
('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب', 'revenue', 'credit').
"""
from _txn import ensure_txn
from _version import assert_unique
import argparse, os, re, sys

KEY = "posting_map_health(uuid)"
OLD_LIST = """      ('AP','liability'),('AR','asset'),('BANK','asset'),('CASH','asset'),
      ('COGS','expense'),('EXPENSE_DEFAULT','expense'),('GR_IR','asset'),
      ('GR_IR_CLEARING','asset'),('INVENTORY','asset'),('REVENUE','revenue'),
      ('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
      ('VAT_PAYABLE','liability'),('VAT_RECEIVABLE','asset')),"""
NEW_LIST = """      ('AP','liability'),('AR','asset'),('BANK','asset'),('CASH','asset'),
      ('COGS','expense'),('EXPENSE_DEFAULT','expense'),('GR_IR','asset'),
      ('GR_IR_CLEARING','asset'),('INVENTORY','asset'),('PURCHASE_DISCOUNT','revenue'),
      ('REVENUE','revenue'),('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
      ('VAT_PAYABLE','liability'),('VAT_RECEIVABLE','asset')),"""


def extract(path):
    txt = open(path, encoding="utf-8").read()
    parts = re.split(r"^-- ===== (.+?) =====$", txt, flags=re.M)
    for i in range(1, len(parts), 2):
        if parts[i].split(" | ")[0].strip() == KEY:
            body = parts[i + 1].strip()
            return body if body.endswith(";") else body + ";"
    sys.exit(f"FAIL: {KEY} مش موجود في {path}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--export", default="docs/measurements/PUBLISHED_FUNCTIONS.sql")
    ap.add_argument("--outdir", default="supabase/migrations")
    ap.add_argument("--version", required=True)
    ap.add_argument("--name", default="posting_map_health_final_state")
    a = ap.parse_args()
    assert_unique(a.outdir, a.version, a.name)

    pub = extract(a.export)
    if OLD_LIST not in pub:
        sys.exit("FAIL: قايمة الـ14 مش زي ما هي متوقعة في نص المنشورة — التوليد متوقف")
    fixed = pub.replace(OLD_LIST, NEW_LIST)
    assert "PURCHASE_DISCOUNT" in fixed and fixed.count("PURCHASE_DISCOUNT") == 1

    L = [f"-- {a.version}_{a.name}.sql",
         "-- بوابة القيم المسموحة في posting_map_health مربوطة بالحالة النهائية: 15 مفتاح مش 14.",
         "-- الـ15 مقاسة من القيد بعد 000200 بأمر واحد: عدّ المفاتيح في pg_get_constraintdef",
         "-- لـ posting_account_map_key_chk (14 قبل 000200 + PURCHASE_DISCOUNT).",
         "-- قبل 000200 كان 14، والفرق PURCHASE_DISCOUNT. وprivate.provision_tenant_core بيزرع 5 (مش 15).",
         "-- الدالة بـ14 كانت بتسيب PURCHASE_DISCOUNT برّه أي فحص (MISSING_KEY / INELIGIBLE_ACCOUNT).",
         "-- نص المنشورة بالحرف + ('PURCHASE_DISCOUNT','revenue') بس. الانحراف ده معلن، مش صامت.",
         "-- مصدر نوع الحساب: 20260506052159_dc3c82bf-f73d-456c-9fbd-24c3ff121460.sql:22.",
         "", fixed, ""]
    mig = os.path.join(a.outdir, f"{a.version}_{a.name}.sql")
    open(mig, "w", encoding="utf-8").write("\n".join(L))

    # الحالة قبل الميجريشن ده: الدالة مش موجودة أصلًا (الحزمة التانية مابتعرّفهاش،
    # عشان مالكها يبقى واحد). فالرجوع بيسقطها، مش بيرجّع نص بـ14 مفتاح.
    R = [f"-- rollback: {a.version}_{a.name}",
         "-- يسقط الدالة: قبل الميجريشن ده كانت مش موجودة (التعريف الوحيد ليها هنا).", "",
         "do $guard$", "begin",
         "  if to_regprocedure('public.posting_map_health(uuid)') is null then",
         f"    raise exception 'rollback {a.version}: الدالة مش موجودة — مفيش حاجة ترجع';",
         "  end if;", "end $guard$;", "",
         "drop function public.posting_map_health(uuid);", ""]
    rb = os.path.join(a.outdir.replace("migrations", "rollbacks"), f"{a.version}_{a.name}_rollback.sql")
    open(rb, "w", encoding="utf-8").write(ensure_txn("\n".join(R)))
    print(f"wrote {mig} and {rb}")


if __name__ == "__main__":
    main()
