#!/usr/bin/env python3
"""قياس فرق منح التنفيذ (EXECUTE) بين المنشورة والبناء — مخرج خام.

المصدر الوحيد للمنشورة: هيدر كل دالة في docs/measurements/PUBLISHED_FUNCTIONS.sql (acl=...).
المقارنة: مجموعة الأدوار اللي عندها EXECUTE، لكل توقيع، على الطرفين.

الاستخدام:
  python3 scripts/parity/grants_diff.py --dsn nazra_g2
  python3 scripts/parity/grants_diff.py --dsn nazra_g2 --list      # أسماء الـ49
  python3 scripts/parity/grants_diff.py --dsn nazra_g2 --json
"""
import argparse, json, re, subprocess, sys

PSQL = "psql"

SQL = """set search_path to public;
select p.oid::regprocedure::text,
       coalesce(array_to_string(p.proacl, '|'), 'DEFAULT'),
       pg_get_userbyid(p.proowner)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public','private')"""


def parse_export(path):
    txt = open(path, encoding="utf-8").read()
    parts = re.split(r"^-- ===== (.+?) =====$", txt, flags=re.M)
    out = []
    for i in range(1, len(parts), 2):
        header = parts[i]
        key = header.split(" | ")[0].strip()
        m = re.search(r"acl=([^|]*)", header)
        acl = m.group(1).strip() if m else "-"
        om = re.search(r"owner=(\S+)", header)
        owner = om.group(1).strip() if om else "postgres"
        roles = set()
        if acl and acl != "-":
            for p in acl.split(","):
                p = p.strip()
                if "=" in p:
                    r = p.split("=")[0].strip()
                    if r.lower() == owner.lower():
                        continue  # المالك دايمًا معاه EXECUTE، مش فرق
                    roles.add("public" if r == "" else r.lower())
        out.append((key, roles))
    return out


def role_set(acl, owner):
    """مجموعة الأدوار اللي عندها EXECUTE في ACL واحد (ACL فاضي = الافتراضي = PUBLIC)."""
    if acl == "DEFAULT":
        return {"public"}
    roles = set()
    for p in acl.split("|"):
        p = p.strip()
        if "=" in p:
            r = p.split("=")[0].strip()
            if r.lower() == owner.lower():
                continue  # المالك دايمًا معاه EXECUTE، مش فرق
            roles.add("public" if r == "" else r.lower())
    return roles


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--export", default="docs/measurements/PUBLISHED_FUNCTIONS.sql")
    ap.add_argument("--dsn", required=True)
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()

    expected = parse_export(a.export)
    r = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-F", "\x1f", "-d", a.dsn, "-c", SQL],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stderr, file=sys.stderr)
        sys.exit(1)
    actual = {}
    for line in r.stdout.split("\n"):
        if line.count("\x1f") == 2:
            sig, acl, owner = line.split("\x1f")
            actual[sig.strip()] = (acl.strip(), owner.strip())

    missing, diff, same = [], [], []
    for key, want in expected:
        if key not in actual:
            missing.append(key)
            continue
        acl, owner = actual[key]
        got = role_set(acl, owner)
        if got == want:
            same.append(key)
        else:
            diff.append({"sig": key, "published": sorted(want), "build": sorted(got)})

    res = {"db": a.dsn, "export": a.export, "export_signatures": len(expected),
           "compared": len(expected) - len(missing), "missing_in_build": len(missing),
           "missing_list": missing, "identical": len(same), "differing": len(diff),
           "differing_list": diff}
    if a.json:
        print(json.dumps(res, ensure_ascii=False, indent=1))
        return
    print(f"db={a.dsn} export={a.export}")
    print(f"توقيعات في التصدير: {len(expected)}")
    print(f"موجودة في البناء ومقارَنة: {len(expected)-len(missing)}")
    print(f"ناقصة من البناء: {len(missing)}")
    for k in missing:
        print(f"  MISSING {k}")
    print(f"ACL مطابق: {len(same)}")
    print(f"ACL مختلف: {len(diff)}")
    if a.list:
        for d in diff:
            print(f"  DIFF {d['sig']}  published={d['published']}  build={d['build']}")


if __name__ == "__main__":
    main()
