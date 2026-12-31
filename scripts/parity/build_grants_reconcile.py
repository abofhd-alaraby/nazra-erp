#!/usr/bin/env python3
"""مصالحة منح التنفيذ (EXECUTE) للدوال مع المنشورة.

المدخل: docs/measurements/PUBLISHED_FUNCTIONS.sql — فيه ACL المنشورة لكل توقيع في الهيدر،
وتعريف الدالة (بالأنواع الحقيقية) في الجسم.
المخرج: ميجريشن يضبط ACL كل توقيع على نفس المنشورة + rollback يرجّع ACL البناء الحالي.

القاعدة: مطابقة نص الدالة مش مطابقة صلاحية. كل توقيع بياخد ACL المنشورة بالحرف.
"""
from _txn import ensure_txn
from _version import assert_unique
import argparse, json, os, re, subprocess, sys, tempfile

PSQL = os.environ.get("PSQL", "psql")
ROLES = ["public", "anon", "authenticated", "service_role"]


def split_args(s):
    out, depth, cur = [], 0, ""
    for ch in s:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur); cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return [a.strip() for a in out if a.strip()]


def types_only(args):
    """يشيل أسماء البارامترات ويسيب الأنواع."""
    res = []
    for a in split_args(args):
        if re.match(r"^out\s", a, flags=re.I):
            continue  # بارامترات OUT مش جزء من توقيع الهوية اللي GRANT بياخده
        a = re.sub(r"^(in|inout|variadic)\s+", "", a, flags=re.I).strip()
        a = re.sub(r"\s+DEFAULT\s+.*$", "", a, flags=re.I).strip()
        a = re.sub(r"\s*=\s*[^,]+$", "", a).strip()
        parts = a.split(None, 1)
        if len(parts) == 2 and not parts[0].upper() in ("TIMESTAMP", "TIME", "DOUBLE", "CHARACTER", "BIT"):
            res.append(parts[1].strip())
        else:
            res.append(a)
    return ", ".join(res)


def nk(key):
    """مفتاح مقارنة: بلا مخطط public، وبلا مسافة بعد الفاصلة. النوع "timestamp with time zone" بيفضل زي ما هو."""
    k = key.strip()
    if k.lower().startswith("public."):
        k = k[len("public."):]
    return k.replace(", ", ",").lower()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--export", default="docs/measurements/PUBLISHED_FUNCTIONS.sql")
    ap.add_argument("--dsn", required=True)
    ap.add_argument("--outdir", default="supabase/migrations")
    ap.add_argument("--version", required=True)
    ap.add_argument("--name", default="function_execute_grants_match_published")
    a = ap.parse_args()
    assert_unique(a.outdir, a.version, a.name)

    txt = open(a.export, encoding="utf-8").read()
    entries = []
    parts = re.split(r"^-- ===== (.+?) =====$", txt, flags=re.M)
    for i in range(1, len(parts), 2):
        header, body = parts[i], parts[i + 1]
        key = header.split(" | ")[0].strip()
        acl_m = re.search(r"acl=([^|]*)", header)
        acl = acl_m.group(1).strip() if acl_m else "-"
        roles = set()
        if acl and acl != "-":
            for p in acl.split(","):
                p = p.strip()
                if "=" in p:
                    roles.add(p.split("=")[0].strip() or "PUBLIC")
        m = re.search(r"CREATE OR REPLACE FUNCTION\s+([\w.]+)\s*\((.*?)\)\s*\n\s*RETURNS", body, re.S)
        if not m:
            continue
        fname, args = m.group(1), types_only(m.group(2))
        entries.append({"key": key, "sig": f"{fname}({args})", "roles": roles})

    print(f"parsed signatures: {len(entries)}")

    # ACL الحالي في البناء (للـrollback). المفتاح بنفس شكل مفتاح التصدير بالحرف:
    # nspname.proname(oidvectortypes) — oidvectortypes بتحط مسافة بعد الفاصلة،
    # وأنواع متعددة الكلمات زي "timestamp with time zone" لازم تفضل زي ما هي.
    # (النسخة القديمة كانت بتشيل كل المسافات فبقت timestampwithtimezone ومفاتيح
    #  تلاتة مالقيتش لها صف، والـrollback رجّعهم PUBLIC بدل الأدوار الأصلية.)
    out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-F", "\x1f", "-d", a.dsn, "-c",
        "set search_path to public;"
        " select n.nspname||'.'||p.proname||'('||oidvectortypes(p.proargtypes)||')',"
        " coalesce(array_to_string(p.proacl,' , '),'DEFAULT') from pg_proc p"
        " join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')"],
        capture_output=True, text=True)
    if out.returncode != 0:
        print(out.stderr, file=sys.stderr)
        sys.exit(1)
    cur = {}
    for line in out.stdout.split("\n"):
        if "\x1f" in line:
            k, v = line.split("\x1f", 1)
            cur[nk(k)] = v

    # الرفض قبل أي كتابة: لو توقيع واحد مالوش صف في كتالوج البناء، مفيش ملف بيتكتب خالص.
    # (قبل كده كان الميجريشن بيتكتب الأول وبعدين الفحص يفشل، فيفضل مخرج جزئي بلا rollback.)
    unresolved = [e["key"] for e in entries if nk(e["key"]) not in cur]
    if unresolved:
        print("FAIL: التوقيعات دي مش موجودة في كتالوج البناء — الـrollback مالوش حالة أصلية يرجّعها:", file=sys.stderr)
        for u in unresolved:
            print("  " + u, file=sys.stderr)
        sys.exit(2)

    L = [f"-- {a.version}_{a.name}.sql",
         "-- مصالحة منح التنفيذ: كل توقيع بياخد ACL المنشورة بالحرف.",
         "-- السبب: مطابقة نص الدالة مش مطابقة صلاحية — البناء كان بيمنح authenticated/service_role",
         "-- على دوال المنشورة مامنحاهمش، وده صلاحية أوسع من المرجع.",
         f"-- العدد: {len(entries)} توقيع.", ""]
    for e in entries:
        L.append(f"-- ===== {e['key']} · live_acl={sorted(e['roles'])} =====")
        L.append(f"revoke all on function {e['sig']} from public, anon, authenticated, service_role;")
        for r in sorted(e["roles"]):
            if r.lower() in ("public",):
                L.append(f"grant execute on function {e['sig']} to public;")
            elif r.lower() != "postgres":
                L.append(f"grant execute on function {e['sig']} to {r.lower()};")
        L.append("")
    mig = os.path.join(a.outdir, f"{a.version}_{a.name}.sql")

    R = [f"-- rollback: {a.version}_{a.name}",
         "-- يرجّع ACL البناء اللي كان قبل الميجريشن (منقول من الكتالوج وقت التوليد).",
         "-- الحارس: بيتوقف لو أي توقيع مش موجود.", "",
         "do $guard$", "begin",
         f"  if to_regprocedure('{entries[0]['sig']}') is null then",
         f"    raise exception 'rollback {a.version}: الدوال مش موجودة — الرجوع متوقف';",
         "  end if;", "end $guard$;", ""]
    for e in entries:
        prev = cur[nk(e["key"])]
        R.append(f"-- ===== {e['key']} · قبل={prev} =====")
        R.append(f"revoke all on function {e['sig']} from public, anon, authenticated, service_role;")
        if prev != "DEFAULT":
            for p in prev.split(" , "):
                p = p.strip()
                if "=" in p:
                    role = p.split("=")[0].strip()
                    if role and role.lower() != "postgres":
                        R.append(f"grant execute on function {e['sig']} to {role};")
        else:
            R.append(f"grant execute on function {e['sig']} to public;  -- ACL افتراضي")
        R.append("")
    rb = os.path.join(a.outdir.replace("migrations", "rollbacks"), f"{a.version}_{a.name}_rollback.sql")

    # الكتابة بعد اكتمال النصين: كل ملف في ملف مؤقت في نفس المجلد، وبعدين os.replace.
    # لو أي خطوة وقعت، مفيش ملف نهائي اتغيّر.
    written = []
    try:
        for path, lines in ((mig, L), (rb, R)):
            fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", suffix=".tmp")
            text = "\n".join(lines)
            if path == rb:
                text = ensure_txn(text)
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(text)
            written.append((tmp, path))
        for tmp, path in written:
            os.replace(tmp, path)
        written = []
    finally:
        for tmp, _ in written:
            if os.path.exists(tmp):
                os.unlink(tmp)
    print(f"wrote {mig} and {rb}")


if __name__ == "__main__":
    main()
