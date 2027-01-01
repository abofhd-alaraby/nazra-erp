"""تفرّد رقم المخرج قبل الكتابة.

الفحص على المخرَج نفسه: لو المولّد هيطلع رقمًا مستخدم بالفعل في الشجرة باسم
تاني، يفشل **قبل** ما يكتب أي ملف — مش بعد ما الملف يتكتب ويتلقط في المراجعة.
"""
import datetime
import re
import sys
from pathlib import Path


def valid_stamp(v: str) -> bool:
    """رقم 14 خانة لازم يكون توقيتًا حقيقيًا: الشهر ١–١٢، اليوم موجود، الدقيقة ٠–٥٩.

    `20261231016000` دقيقته ٦٠ — مش توقيت. المولّد كان بيعدّيها لأن الفحص كان
    على عدد الخانات بس.
    """
    if not re.fullmatch(r"\d{14}", v or ""):
        return False
    try:
        dt = datetime.datetime.strptime(v, "%Y%m%d%H%M%S")
    except ValueError:
        return False
    return dt.strftime("%Y%m%d%H%M%S") == v


def assert_unique(outdir: str, version: str, name: str) -> None:
    if not valid_stamp(version):
        sys.exit(f"FAIL: رقم المخرج {version!r} مش توقيت صالح (YYYYMMDDHHMMSS) — التوليد متوقف")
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
