#!/usr/bin/env python3
"""count_txn_commands.py — عدّ أوامر المعاملة على المستوى الأعلى في ملفات الترحيل/التراجع.

المعيار (ج) في docs/deploy-target-guard.md: بنجرّد كتل $tag$…$tag$ والنصوص والتعليقات،
وبعدين بنعدّ سطر على المستوى الأعلى بيبدأ بـ begin|start transaction|commit|abort|rollback|end
متبوع بـ ;. الرقم المتوقع على الشجرة الحالية: 34 (23 ترحيل + 11 تراجع).

الرانر مش بيستخدم العدّ ده: الفحص النصي اتشال، والمنع بقى من محرّك القاعدة جوه DO/EXECUTE.
السكربت ده للتوثيق وإعادة إنتاج الرقم، مش بوابة.
"""
import re, sys, glob, os

PAT = re.compile(r'^[ \t]*(begin|start[ \t]+transaction|commit|abort|rollback|end)[ \t]*;', re.I)


def strip_bodies(txt):
    out, i, n = [], 0, len(txt)
    while i < n:
        m = re.match(r'\$([A-Za-z_][A-Za-z0-9_]*)?\$', txt[i:])
        if m:
            tag = m.group(0)
            j = txt.find(tag, i + len(tag))
            i = n if j < 0 else j + len(tag)
            out.append('\n')
            continue
        c = txt[i]
        if c in "'\"":
            q = c
            i += 1
            while i < n:
                if txt[i] == q:
                    if i + 1 < n and txt[i + 1] == q:
                        i += 2
                        continue
                    i += 1
                    break
                i += 1
            continue
        if txt.startswith('--', i):
            j = txt.find('\n', i)
            i = n if j < 0 else j
            continue
        if txt.startswith('/*', i):
            j = txt.find('*/', i)
            i = n if j < 0 else j + 2
            continue
        out.append(c)
        i += 1
    return ''.join(out)


def main(root='.'):
    files = sorted(glob.glob(os.path.join(root, 'supabase/migrations/*.sql')) +
                   glob.glob(os.path.join(root, 'supabase/rollbacks/*.sql')))
    hits = []
    for f in files:
        try:
            txt = open(f, encoding='utf-8', errors='ignore').read()
        except OSError:
            continue
        if any(PAT.match(l) for l in strip_bodies(txt).splitlines()):
            hits.append(f)
    mig = [f for f in hits if '/migrations/' in f]
    rol = [f for f in hits if '/rollbacks/' in f]
    print('files scanned: %d' % len(files))
    print('top-level transaction commands: %d (%d migrations + %d rollbacks)' % (len(hits), len(mig), len(rol)))
    for f in hits:
        print('  ' + f)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else '.'))
