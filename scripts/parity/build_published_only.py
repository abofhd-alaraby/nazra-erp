#!/usr/bin/env python3
"""الحزمة التانية: الدوال الموجودة على المنشورة بس (ما عدا _money_impl اللي في الحزمة الأولى).

نص المنشورة بالحرف · ترتيب طوبولوجي حسب الاعتماديات بين الدوال دي نفسها ·
rollback بحارس أساس.
"""
import re
from _txn import ensure_txn
from _version import assert_unique
import argparse, json, os, re, sys


ENUM_TYPES = ["payment_method", "document_status", "balance_type", "account_type", "app_role"]


def qual_sig(key):
    """توقيع مؤهل بالمخطط بنفس شكل oidvectortypes: public.f(a, b)."""
    name, args = key.split("(", 1)
    args = args.rsplit(")", 1)[0]
    if "." not in name:
        name = "public." + name
    return name + "(" + ", ".join(a.strip() for a in args.split(",") if a.strip()) + ")"

def _qualify(sql):
    """يؤهل أنواع الـenums باسم المخطط — عشان التعريف مايعتمدش على search_path."""
    for e in ENUM_TYPES:
        sql = re.sub(r"::(?!public\.)" + e + r"\b", "::public." + e, sql)
    # نوع من مخطط الإضافات: RETURNS SETOF mv_ar_aging لازم يتأهل باسم مخططه.
    sql = re.sub(r"(?<!extensions\.)\bmv_ar_aging\b", "extensions.mv_ar_aging", sql)
    return sql


def _semi(sql):
    sql = sql.rstrip()
    return sql if sql.endswith(";") else sql + ";"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--reconcile", default="/tmp/reconcile.json")
    ap.add_argument("--outdir", default="supabase/migrations")
    ap.add_argument("--docs", default="docs/reports")
    ap.add_argument("--version", required=True)
    ap.add_argument("--name", default="published_only_functions")
    a = ap.parse_args()
    assert_unique(a.outdir, a.version, a.name)

    rows = json.load(open(a.reconcile, encoding="utf-8"))
    # مستبعدة من الحزمة دي لأن لها مالك واحد في ملف تاني:
    # posting_map_health — بوابة القيم فيها مربوطة بالحالة النهائية (15 مفتاح)،
    # فتعريفها في 20261231050000 بس. تعريفين لنفس الدالة = مالكين، وده مرفوض.
    OWNED_ELSEWHERE = {"posting_map_health(uuid)"}
    pub_only = [x for x in rows if not x["in_main"]
                and not x["key"].startswith("_money_impl_")
                and x["key"] not in OWNED_ELSEWHERE]
    print(f"published-only (excluding _money_impl): {len(pub_only)}")

    names = {x["key"].split("(")[0].split(".")[-1]: x for x in pub_only}
    # اعتماديات: دالة بتظهر في جسم دالة تانية
    deps = {n: set() for n in names}
    for n, x in names.items():
        body = x["pub_def"]
        for other in names:
            if other != n and re.search(r"\b" + re.escape(other) + r"\s*\(", body):
                deps[n].add(other)

    order, seen, cyc = [], set(), []
    def visit(n, stack):
        if n in seen:
            return
        if n in stack:
            cyc.append(n)
            return
        stack.add(n)
        for d in sorted(deps.get(n, ())):
            visit(d, stack)
        stack.discard(n)
        seen.add(n)
        order.append(n)
    for n in sorted(names):
        visit(n, set())

    L = [f"-- {a.version}_{a.name}.sql",
         "-- الحزمة التانية: دوال موجودة على المنشورة بس — نص المنشورة بالحرف.",
         f"-- العدد: {len(order)} دالة · الترتيب طوبولوجي حسب الاعتماديات بينهم.",
         f"-- دورات اعتماديات: {len(cyc)}" + (f" ({', '.join(cyc)})" if cyc else ""), ""]
    # انحراف معلن: التعريف الثلاثي لـ_has_posted_journal على المنشورة فيه
    # `_tenant_id uuid DEFAULT NULL`. الـDEFAULT بيخلّي النداء الثنائي
    # `_has_posted_journal('approved', id)` ملتبسًا بين توقيعين ⇒
    # `ERROR: function public._has_posted_journal(unknown, uuid) is not unique`
    # وقت التنفيذ (اعتماد فاتورة/تسجيل دفعة). فبيتشال هنا، والتوقيعين بيفضلوا.
    NO_DEFAULT = {"_has_posted_journal(text,uuid,uuid)"}

    def _strip_default(key, body):
        if key not in NO_DEFAULT:
            return body
        return re.sub(r"\s+DEFAULT\s+NULL(::[\w\[\] ]+)?(?=[,\n)])", "", body, count=1)

    for n in order:
        L += [f"-- ===== {names[n]['key']} =====", _qualify(_strip_default(names[n]["key"], _semi(names[n]["pub_def"]))), ""]
    mig = os.path.join(a.outdir, f"{a.version}_{a.name}.sql")
    open(mig, "w", encoding="utf-8").write("\n".join(L))

    first = qual_sig(names[order[0]]["key"]) if order else None
    R = [f"-- rollback: {a.version}_{a.name}",
         "-- يسقط الدوال اللي الحزمة دي ضافتها (بالعكس من ترتيب الإنشاء).",
         "-- الحارس مربوط بأثر التطبيق نفسه، وبالتوقيع الكامل مش بالاسم: لو أول دالة في الحزمة",
         "-- مش موجودة بنفس التوقيع، مفيش حاجة ترجع.", "",
         "do $guard$", "begin",
         f"  if to_regprocedure('{first}') is null then",
         f"    raise exception 'rollback {a.version}: أثر الميجريشن مش موجود (الدوال مش موجودة) — الرجوع متوقف';",
         "  end if;", "end $guard$;", ""]
    if order:
        nm_list = ", ".join("'" + qual_sig(names[n]["key"]) + "'" for n in order)
        R += ["-- إسقاط دوال الحزمة بالتوقيع الحقيقي من pg_proc (مش من نص المفتاح)",
              "do $drop$", "declare r record;", "begin",
              "  for r in select p.oid::regprocedure as sig from pg_proc p",
              "             join pg_namespace n on n.oid = p.pronamespace",
              "            where n.nspname in ('public','private')",
              f"              and n.nspname || '.' || p.proname || '(' || oidvectortypes(p.proargtypes) || ')' = any (array[{nm_list}]) loop",
              "    execute 'drop function ' || r.sig;",
              "  end loop;", "end $drop$;"]
    rb = os.path.join(a.outdir.replace("migrations", "rollbacks"), f"{a.version}_{a.name}_rollback.sql")
    open(rb, "w", encoding="utf-8").write(ensure_txn("\n".join(R)))

    M = ["# الحزمة التانية — دوال على المنشورة بس (مُولَّد)", "",
         f"**الميجريشن:** `{a.version}_{a.name}.sql` · **العدد:** {len(order)} · **ترتيب طوبولوجي** حسب الاعتماديات بينهم.", "",
         "| # | الدالة | الاعتماديات داخل الحزمة |", "|---|---|---|"]
    for i, n in enumerate(order, 1):
        M.append(f"| {i} | `{names[n]['key']}` | {', '.join(f'`{d}`' for d in sorted(deps[n])) or '—'} |")
    M.append("")
    open(os.path.join(a.docs, "PUBLISHED_ONLY_branchA.md"), "w", encoding="utf-8").write("\n".join(M))
    print(f"wrote {mig} ({len(order)}) · {rb} · table")


if __name__ == "__main__":
    main()
