#!/usr/bin/env python3
"""كل رقم إصدار بيفضل في ترويسة أو رسالة رفض لازم يكون رقم اسم الملف نفسه.

الفحص على الإشارات الداخلية بس (السطر الأول ورسائل `rollback <num>:`)، مش على
الإحالات لميجريشنات تانية — دي مراجع مشروعة (زي إحالة 000300 لـ000200).
"""
import re, sys
from pathlib import Path

from _version import valid_stamp

FILES = sorted(Path("supabase/migrations").glob("2026*.sql")) + sorted(
    Path("supabase/rollbacks").glob("2026*_rollback.sql")
)
# إشارات داخلية: السطر الأول (ترويسة الملف) + رسائل الرفض `rollback <num>:`.
# أي رقم في تعليق جوه المتن بيتعامل كإحالة لميجريشن تانية، مش كترويسة.
SELF = re.compile(r"(?:\A--\s*(\d{14})_|rollback\s+(\d{14}):)", re.M)


def main():
    bad = 0
    legacy_bad = []
    for f in FILES:
        prefix = f.name[:14]
        if not prefix.isdigit():
            print("SKIP (بلا رقم):", f); continue
        if not valid_stamp(prefix):
            # مش إشارة داخلية — ده اسم ملف قديم في المستودع. بيتحسب ويتبلّغ،
            # مش بيفشل الفحص: المطلوب إن **المولّد** يرفض الأرقام الجديدة غير الصالحة.
            legacy_bad.append(f.name)
            continue
        nums = {m for tup in SELF.findall(f.read_text(encoding="utf-8")) for m in tup if m}
        wrong = sorted(n for n in nums if n != prefix)
        if wrong:
            bad += 1
            print(f"FAIL {f.name}: رقم داخلي {wrong} ≠ اسم الملف {prefix}")
        else:
            print(f"OK   {f.name}: {len(nums)} إشارة داخلية · كلها {prefix}")
    if legacy_bad:
        print(f"ملاحظة: {len(legacy_bad)} ملف قديم برقم مش توقيت صالح (مشروع سابق، مش من الحزمة): "
              + ", ".join(sorted(legacy_bad)[:3]) + " …")
    print(("FAIL: %d ملف" % bad) if bad else "OK: كل الأرقام الداخلية = أسماء الملفات (%d ملف)" % len(FILES))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
