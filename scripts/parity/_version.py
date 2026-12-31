"""تفرّد رقم المخرج قبل الكتابة.

الفحص على المخرَج نفسه: لو المولّد هيطلع رقمًا مستخدم بالفعل في الشجرة باسم
تاني، يفشل **قبل** ما يكتب أي ملف — مش بعد ما الملف يتكتب ويتلقط في المراجعة.
"""
import re
import sys
from pathlib import Path


def assert_unique(outdir: str, version: str, name: str) -> None:
    if not re.fullmatch(r"\d{14}", version or ""):
        sys.exit(f"FAIL: رقم المخرج {version!r} مش 14 رقم — التوليد متوقف")
    mine = f"{version}_{name}.sql"
    clash = []
    for d in (outdir, Path(outdir).parent / "rollbacks"):
        if not Path(d).is_dir():
            continue
        for p in sorted(Path(d).glob(f"{version}_*.sql")):
            if p.name not in (mine, f"{version}_{name}_rollback.sql"):
                clash.append(str(p))
    if clash:
        sys.exit("FAIL: الرقم " + version + " مستخدم بالفعل في الشجرة بأسماء تانية: "
                 + ", ".join(clash) + " — التوليد متوقف قبل أي كتابة")
