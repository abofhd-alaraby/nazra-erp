#!/usr/bin/env python3
"""count_txn_statements.py — عدّ أوامر المعاملة على مستوى **الجملة**، مش السطر.

النطاق المعلن: `supabase/migrations/*.sql` و`supabase/rollbacks/*.sql` بس — مش كل الشجرة.
الطريقة: تحليل نحوي بسيط — إزالة التعليقات والنصوص وكتل `$tag$…$tag$`، ثم **تقسيم على
`;`** لاستخراج الجمل، ثم تصنيف أول كلمات كل جملة. ده مش تحليل نحوي كامل لـSQL، لكنه
بيشتغل على **الجمل** زي ما المحرّك بيستقبلها، مش على مطابقة سطر بنمط.

بيطبع:
  files scanned
  files with a top-level transaction statement
  top-level transaction statements   (الرقم اللي الوثيقة بتقوله)
  breakdown by keyword
"""
import re, sys, glob, os, collections

TXN = [
    ('start transaction', 2), ('prepare transaction', 2), ('release savepoint', 2),
    ('set transaction', 2),
    ('commit', 1), ('rollback', 1), ('abort', 1), ('begin', 1), ('end', 1), ('savepoint', 1),
]


def strip_and_split(txt):
    # أسطر أوامر psql (`\set`, `\i` …) مش SQL ومبتنتهيش بـ`;` — لو ما اتشالتش، بتلزق في
    # الجملة اللي بعدها و`BEGIN;` يختفي من التصنيف (ده اللي كان بيطلّع begin=31 · commit=34).
    txt = '\n'.join(l for l in txt.split('\n') if not l.lstrip().startswith('\\'))
    out, buf = [], []
    i, n = 0, len(txt)
    while i < n:
        m = re.match(r'\$([A-Za-z_][A-Za-z0-9_]*)?\$', txt[i:])
        if m:
            tag = m.group(0)
            j = txt.find(tag, i + len(tag))
            i = n if j < 0 else j + len(tag)
            buf.append(' <body> ')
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
            buf.append(' <str> ')
            continue
        if txt.startswith('--', i):
            j = txt.find('\n', i)
            i = n if j < 0 else j
            continue
        if txt.startswith('/*', i):
            j = txt.find('*/', i)
            i = n if j < 0 else j + 2
            continue
        if c == ';':
            out.append(''.join(buf))
            buf = []
            i += 1
            continue
        buf.append(c)
        i += 1
    if ''.join(buf).strip():
        out.append(''.join(buf))
    return out


def classify(stmt):
    s = ' '.join(stmt.split()).lower().lstrip('(').strip()
    if not s or s.startswith('\\'):
        return None
    for kw, words in TXN:
        parts = s.split()
        if len(parts) >= words and ' '.join(parts[:words]) == kw:
            return kw
    return None


def main(root='.'):
    files = sorted(glob.glob(os.path.join(root, 'supabase/migrations/*.sql')) +
                   glob.glob(os.path.join(root, 'supabase/rollbacks/*.sql')))
    hit_files, breakdown = [], collections.Counter()
    for f in files:
        try:
            txt = open(f, encoding='utf-8', errors='ignore').read()
        except OSError:
            continue
        kws = [k for k in (classify(s) for s in strip_and_split(txt)) if k]
        if kws:
            hit_files.append(f)
            breakdown.update(kws)
    print('files scanned: %d' % len(files))
    print('files with a top-level transaction statement: %d' % len(hit_files))
    print('top-level transaction statements: %d' % sum(breakdown.values()))
    keys = ['begin', 'commit', 'rollback', 'abort', 'start transaction', 'end', 'savepoint',
            'release savepoint', 'prepare transaction', 'set transaction']
    print('breakdown: ' + ', '.join('%s=%d' % (k, breakdown.get(k, 0)) for k in keys))
    for f in hit_files:
        print('  ' + f)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else '.'))
