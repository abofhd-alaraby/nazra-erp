#!/usr/bin/env python3
"""مصالحة دوال المنشورة مع main — استخراج ومقارنة بالبصمات.

المدخل ١: ملف تصدير المنشورة (pg_get_functiondef بالحرف + الميتاداتا).
المدخل ٢: قاعدة مبنية من main (--dsn).

المخرج: JSON بمفتاح كل دالة، نص الطرفين، وبصمة SHA-256 للنص الخام
وبصمة تانية للنص بعد تطبيع المسافات (عشان مقارنة المعنى مش التنسيق).
"""
import argparse, hashlib, json, os, re, subprocess, sys

PSQL = os.environ.get("PSQL", "psql")


def q(dsn, sql):
    out = subprocess.run([PSQL, "-X", "-q", "-A", "-t", "-F", "\x1f", "-d", dsn, "-c", sql],
                         capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit("query failed: " + out.stderr.strip())
    return [l.split("\x1f") for l in out.stdout.split("\n") if l.strip()]


def norm(s):
    """تطبيع للمقارنة: مسافات موحّدة، بدون أسطر فاضية."""
    s = re.sub(r"\s+", " ", s or "").strip()
    s = s.rstrip(";").strip()
    # تأهيل أنواع الـenums مش فرق معنى: ::public.X و::X نفس النوع.
    for e in ("payment_method", "document_status", "balance_type", "account_type", "app_role"):
        s = s.replace("::public." + e, "::" + e)
    s = s.replace("extensions.mv_ar_aging", "mv_ar_aging")
    return s


def sha(s):
    return hashlib.sha256((s or "").encode("utf-8")).hexdigest()


def norm_key(k):
    """schema.name(a, b) -> name(a,b)

    المسافة بعد الفاصلة بس هي اللي بتتشال. النوع متعدد الكلمات زي
    "timestamp with time zone" بيفضل زي ما هو: النسخة القديمة كانت بتشيل
    كل المسافات فبقى timestampwithtimezone، والتوقيع ده مالوش وجود في الكتالوج
    فحارس الرجوع وإسقاط الدوال كانوا بيدوّروا على مفتاح مش موجود.
    """
    k = k.strip().replace(", ", ",")
    if "(" not in k:
        k = k.lower()
    else:
        base, _, args = k.partition("(")
        k = (base + "(" + args).lower()
    if k.startswith("public."):
        k = k[len("public."):]
    return k


def parse_export(path):
    """يرجع {key: {meta, def, group}} من ملف التصدير."""
    txt = open(path, encoding="utf-8").read()
    # الملف مقسوم بعناوين: -- ===== key | meta =====
    parts = re.split(r"^-- ===== (.+?) =====$", txt, flags=re.M)
    out = {}
    group = "?"
    for i in range(1, len(parts), 2):
        header, body = parts[i], parts[i + 1]
        key, _, meta = header.partition(" | ")
        key = norm_key(key)
        # الجسم ينتهي عند أول تعليق كبير
        body = re.split(r"^-- ####", body, flags=re.M)[0]
        body = re.split(r"^-- ==========", body, flags=re.M)[0]
        out[key] = {"meta": meta.strip(), "def": body.strip(), "group": group}
    # تحديد المجموعات من عناوين ####
    for m in re.finditer(r"^-- ####+ (GROUP \w+)", txt, flags=re.M):
        pass
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--export", required=True)
    ap.add_argument("--dsn", required=True)
    ap.add_argument("--out", default="/tmp/reconcile.json")
    a = ap.parse_args()

    pub = parse_export(a.export)
    print(f"parsed published functions: {len(pub)}")

    # جلب تعريفات main بنفس المفاتيح
    keys = sorted(pub)
    rows = q(a.dsn, """
        select n.nspname||'.'||p.proname||'('||oidvectortypes(p.proargtypes)||')' as key,
               replace(replace(pg_get_functiondef(p.oid), chr(10), chr(2)), chr(13), chr(2)) as def,
               p.prosecdef::text, coalesce(array_to_string(p.proconfig,','),'-'),
               coalesce(array_to_string(p.proacl,' | '),'-'),
               p.provolatile::text, p.proisstrict::text, r.rolname
        from pg_proc p join pg_namespace n on n.oid=p.pronamespace
        join pg_roles r on r.oid=p.proowner
        where n.nspname in ('public','private')""")
    mn = {}
    for r in rows:
        r[0] = norm_key(r[0])
        if len(r) < 8:
            continue
        mn[r[0]] = {"def": r[1].replace(chr(2), "\n"),
                    "prosecdef": r[2], "proconfig": r[3], "proacl": r[4],
                    "provolatile": r[5], "proisstrict": r[6], "owner": r[7]}
    print(f"parsed main functions: {len(mn)}")

    res = []
    for k in keys:
        p = pub[k]
        m = mn.get(k)
        res.append({
            "key": k,
            "in_main": bool(m),
            "pub_sha": sha(norm(p["def"])),
            "main_sha": sha(norm(m["def"])) if m else None,
            "same": bool(m) and sha(norm(p["def"])) == sha(norm(m["def"])),
            "pub_len": len(norm(p["def"])),
            "main_len": len(norm(m["def"])) if m else 0,
            "pub_meta": p["meta"],
            "main_meta": (f"prosecdef={m['prosecdef']} | proconfig={m['proconfig']} | proacl={m['proacl']} | "
                          f"provolatile={m['provolatile']} | proisstrict={m['proisstrict']} | owner={m['owner']}") if m else "",
            "pub_def": p["def"],
            "main_def": m["def"] if m else "",
        })
    json.dump(res, open(a.out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    same = sum(1 for r in res if r["same"])
    print(f"identical after normalization: {same} / {len(res)} · different: {len(res)-same}")


if __name__ == "__main__":
    main()
