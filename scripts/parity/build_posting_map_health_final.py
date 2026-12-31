#!/usr/bin/env python3
"""بوابة القيم المسموحة في posting_map_health مربوطة بالحالة النهائية.

المنشورة (ومعاها المستودع) بتعرّف 14 مفتاح في expected. الميجريشن
20261231030000 بيوسّع قيد posting_account_map_key_chk لـ15 (PURCHASE_DISCOUNT)
لأن private.provision_tenant_core بيزرع 15. يعني الحالة النهائية 15 مفتاح،
والدالة بـ14 — فالمفتاح الخمستاشر بيتزرع ومش بيتفحص (لا MISSING_KEY ولا
INELIGIBLE_ACCOUNT).

المخرج: ميجريشن يعيد تعريف الدالة بنص المنشورة بالحرف + المفتاح الخمستاشر،
وrollback يرجّع نص المنشورة بـ14.

نوع الحساب المتوقع لـPURCHASE_DISCOUNT = revenue، مأخوذ من
20260506052159_dc3c82bf-f73d-456c-9fbd-24c3ff121460.sql:22
('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب', 'revenue', 'credit').
"""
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
    ap.add_argument("--version", default="20261231000300")
    ap.add_argument("--name", default="posting_map_health_final_state")
    a = ap.parse_args()

    pub = extract(a.export)
    if OLD_LIST not in pub:
        sys.exit("FAIL: قايمة الـ14 مش زي ما هي متوقعة في نص المنشورة — التوليد متوقف")
    fixed = pub.replace(OLD_LIST, NEW_LIST)
    assert "PURCHASE_DISCOUNT" in fixed and fixed.count("PURCHASE_DISCOUNT") == 1

    L = [f"-- {a.version}_{a.name}.sql",
         "-- بوابة القيم المسموحة في posting_map_health مربوطة بالحالة النهائية: 15 مفتاح مش 14.",
         "-- السبب: 20261231030000 بيوسّع posting_account_map_key_chk لـ15، وprivate.provision_tenant_core",
         "-- بيزرع 15. الدالة بـ14 كانت بتسيب PURCHASE_DISCOUNT برّه أي فحص (MISSING_KEY / INELIGIBLE_ACCOUNT).",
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
    open(rb, "w", encoding="utf-8").write("\n".join(R))
    print(f"wrote {mig} and {rb}")


if __name__ == "__main__":
    main()
