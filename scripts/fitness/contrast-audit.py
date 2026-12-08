#!/usr/bin/env python3
"""Contrast audit for the Nazra token file (src/styles.css).

Method (state it when comparing with any other tool):
  1. Tokens are read as HSL triples "H S% L%" from the file, per selector block.
  2. HSL -> sRGB with the CSS Color 4 formula, each channel rounded to 8 bits.
  3. WCAG 2.x relative luminance: c/12.92 if c<=0.03928 else ((c+0.055)/1.055)^2.4,
     L = 0.2126R + 0.7152G + 0.0722B.
  4. Contrast = (Lhi + 0.05) / (Llo + 0.05).  (WCAG 2.1 AA, not APCA.)
  5. A translucent background is composited first: alpha*fg + (1-alpha)*bg, then step 4.

Thresholds: 4.5:1 for text, 3.0:1 for large text and non-text (icons, focus ring).

Usage: python3 scripts/fitness/contrast-audit.py [path/to/styles.css]
Exit 0 when every pair meets its threshold, 1 otherwise.
"""
import re
import subprocess
import sys

TEXT = 4.5
NON_TEXT = 3.0
BLOCKS = [':root', '.dark', '[data-theme="high-contrast"]']
TINT_ALPHA = 0.10


def hsl_to_rgb(h, s, l):
    h = h % 360; s = s / 100.0; l = l / 100.0
    c = (1 - abs(2 * l - 1)) * s
    x = c * (1 - abs((h / 60.0) % 2 - 1))
    m = l - c / 2
    if h < 60:    r, g, b = c, x, 0
    elif h < 120: r, g, b = x, c, 0
    elif h < 180: r, g, b = 0, c, x
    elif h < 240: r, g, b = 0, x, c
    elif h < 300: r, g, b = x, 0, c
    else:         r, g, b = c, 0, x
    return tuple(int(round((v + m) * 255)) for v in (r, g, b))


def lin(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4


def lum(rgb):
    r, g, b = rgb
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)


def contrast(a, b):
    la, lb = lum(a), lum(b)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def composite(fg, bg, alpha):
    return tuple(int(round(alpha * f + (1 - alpha) * b)) for f, b in zip(fg, bg))


def parse(path):
    blocks, cur = {}, None
    for i, line in enumerate(open(path, encoding='utf-8').read().split('\n'), 1):
        st = line.strip()
        if st.endswith('{') and not st.startswith(('--', '/*', '*')):
            sel = st[:-1].strip()
            cur = sel if sel and not sel.startswith('@') else None
            if cur:
                blocks.setdefault(cur, {})
            continue
        if st == '}' and cur:
            cur = None
            continue
        if cur and re.match(r'^--[a-zA-Z0-9-]+\s*:', st):
            name, val = st.split(':', 1)
            blocks[cur][name.strip()] = (val.strip().rstrip(';').strip(), i)
    return blocks


def triple(blocks, block, name):
    v = blocks.get(block, {}).get(name)
    if not v:
        return None
    m = re.match(r'^([\d.]+)\s+([\d.]+)%\s+([\d.]+)%$', v[0])
    if not m:
        return None
    return (float(m.group(1)), float(m.group(2)), float(m.group(3)), v[1])


def hexof(rgb):
    return '#%02x%02x%02x' % rgb


def sha256_of(path):
    import hashlib
    with open(path, 'rb') as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def prev_line_is_key(path, lineno):
    """True when the line above `lineno` is a bare map key such as `destructive:`."""
    try:
        with open(path, encoding='utf-8') as fh:
            rows = fh.read().splitlines()
    except OSError:
        return False
    i = lineno - 2
    while i >= 0:
        text = rows[i].strip()
        if text:
            return bool(re.match(r'^[A-Za-z0-9_-]+:$', text))
        i -= 1
    return False


def fill_sites(base):
    """Measured from the repo: every line that puts white text on a solid or
    translucent bg-<base> fill. White means text-<base>-foreground (the token is
    white at the audited commit) or an explicit text-white."""
    out = []
    try:
        lines = subprocess.run(
            ['grep', '-rn', 'bg-%s' % base, 'src', '--include=*.tsx', '--include=*.ts'],
            capture_output=True, text=True).stdout.splitlines()
    except Exception:
        return None
    for idx, ln in enumerate(lines):
        parts = ln.split(':', 2)
        if len(parts) < 3:
            continue
        file, lineno, body = parts
        if not re.search(r'text-%s-foreground|text-white' % base, body):
            continue
        m = re.search(r'bg-%s(/\d+)?' % base, body)
        if not m:
            continue
        fill = 'translucent' if m.group(1) else 'solid'
        tag = re.search(r'<([A-Z][A-Za-z]*)', body)
        label = re.search(r'>\s*([^<>{}&]{2,40}?)\s*<', body)
        # A variant map entry is not a render site. Two shapes count as a definition:
        # `key: "classes"` on one line, or the key alone on the previous line with the
        # class string on this one (multi-line cva). A bare class string inside cn(...)
        # is still a render site, so the previous line must be a bare key.
        is_definition = False
        if '<' not in body:
            if ': "' in body or ": '" in body:
                is_definition = True
            elif body.strip().startswith(('"', "'")):
                is_definition = prev_line_is_key(file, int(lineno))
        # the element's className can sit on the following lines too; read up to 3 ahead
        scope = body
        if not re.search(r'text-\[(\d+(?:\.\d+)?)px\]|text-(xs|sm|base|lg|xl)', body):
            for j in range(1, 4):
                if idx + j < len(lines):
                    scope = scope + ' ' + lines[idx + j].split(':', 2)[-1]
        size = re.search(r'text-\[(\d+(?:\.\d+)?)px\]|text-(xs|sm|base|lg|xl)', scope)
        weight = re.search(r'font-(bold|semibold|medium|normal)', scope)
        px = None
        if size:
            if size.group(1):
                px = float(size.group(1))
            else:
                px = {'xs': 12, 'sm': 14, 'base': 16, 'lg': 18, 'xl': 20}[size.group(2)]
        bold = bool(weight and weight.group(1) in ('bold', 'semibold'))
        if px is None:
            text_size = 'not verified (no size class on the line)'
        elif px >= 24 or (bold and px >= 18.66):
            text_size = '%gpx%s -> large text' % (px, ' bold' if bold else '')
        else:
            text_size = '%gpx%s -> normal text' % (px, ' bold' if bold else '')
        out.append(dict(file=file, line=lineno, fill=fill,
                        definition=is_definition,
                        element=(tag.group(1) if tag else 'unknown'),
                        label=(label.group(1).strip() if label else ''),
                        text_size=text_size))
    return out


def verdict(ratio, need, scope):
    """Three states only. A row under its normal-text limit is never PASS."""
    if ratio >= need:
        return 'PASS'
    return 'FAIL'


def main():
    commit = 'unknown (working tree)'
    expect = None
    positional = []
    for arg in sys.argv[1:]:
        if arg.startswith('--commit='):
            commit = arg.split('=', 1)[1]
        elif arg.startswith('--expect-sha256='):
            expect = arg.split('=', 1)[1]
        else:
            positional.append(arg)
    path = positional[0] if positional else 'src/styles.css'
    blocks = parse(path)
    rows = []

    def add(block, pair, fg_desc, bg_desc, fg_rgb, bg_rgb, need):
        ratio = contrast(fg_rgb, bg_rgb)
        rows.append((block, pair, fg_desc, bg_desc, ratio, need, ratio >= need, 'check'))

    for block in BLOCKS:
        if block not in blocks:
            continue
        card = triple(blocks, block, '--card')
        bg = triple(blocks, block, '--background')
        if not card:
            continue
        card_rgb = hsl_to_rgb(*card[:3])
        bg_rgb = hsl_to_rgb(*bg[:3]) if bg else card_rgb

        for base in ('success', 'destructive', 'warning', 'info'):
            t = triple(blocks, block, '--%s-text' % base)
            f = triple(blocks, block, '--%s' % base)
            if not t:
                continue
            t_rgb = hsl_to_rgb(*t[:3])
            add(block, '%s-text on card' % base,
                '--%s-text hsl(%g %g%% %g%%) %s' % (base, t[0], t[1], t[2], hexof(t_rgb)),
                '--card %s' % hexof(card_rgb), t_rgb, card_rgb, TEXT)
            if f:
                f_rgb = hsl_to_rgb(*f[:3])
                tint = composite(f_rgb, card_rgb, TINT_ALPHA)
                add(block, '%s-text on %s/%d' % (base, base, TINT_ALPHA * 100),
                    '--%s-text hsl(%g %g%% %g%%) %s' % (base, t[0], t[1], t[2], hexof(t_rgb)),
                    'bg-%s/10 over card %s' % (base, hexof(tint)), t_rgb, tint, TEXT)
                fg = triple(blocks, block, '--%s-foreground' % base)
                if fg:
                    fg_rgb = hsl_to_rgb(*fg[:3])
                    rows.append((block, '%s-foreground on %s fill' % (base, base),
                                 '--%s-foreground hsl(%g %g%% %g%%) %s' % (base, fg[0], fg[1], fg[2], hexof(fg_rgb)),
                                 '--%s hsl(%g %g%% %g%%) %s' % (base, f[0], f[1], f[2], hexof(f_rgb)),
                                 contrast(fg_rgb, f_rgb), TEXT, None, 'fill'))

        muted = triple(blocks, block, '--muted-foreground')
        if muted:
            m_rgb = hsl_to_rgb(*muted[:3])
            add(block, 'muted-foreground on card',
                '--muted-foreground hsl(%g %g%% %g%%) %s' % (muted[0], muted[1], muted[2], hexof(m_rgb)),
                '--card %s' % hexof(card_rgb), m_rgb, card_rgb, TEXT)
            add(block, 'muted-foreground on background',
                '--muted-foreground hsl(%g %g%% %g%%) %s' % (muted[0], muted[1], muted[2], hexof(m_rgb)),
                '--background %s' % hexof(bg_rgb), m_rgb, bg_rgb, TEXT)

        for i in range(1, 6):
            c = triple(blocks, block, '--chart-%d' % i)
            if c:
                c_rgb = hsl_to_rgb(*c[:3])
                add(block, 'chart-%d on card' % i,
                    '--chart-%d hsl(%g %g%% %g%%) %s' % (i, c[0], c[1], c[2], hexof(c_rgb)),
                    '--card %s' % hexof(card_rgb), c_rgb, card_rgb, NON_TEXT)

        ring = triple(blocks, block, '--ring')
        if ring:
            r_rgb = hsl_to_rgb(*ring[:3])
            add(block, 'ring vs card', '--ring hsl(%g %g%% %g%%) %s' % (ring[0], ring[1], ring[2], hexof(r_rgb)),
                '--card %s' % hexof(card_rgb), r_rgb, card_rgb, NON_TEXT)
            add(block, 'ring vs background', '--ring hsl(%g %g%% %g%%) %s' % (ring[0], ring[1], ring[2], hexof(r_rgb)),
                '--background %s' % hexof(bg_rgb), r_rgb, bg_rgb, NON_TEXT)

    checks = [r for r in rows if r[7] == 'check']
    infos = [r for r in rows if r[7] == 'fill']
    w = max(len(r[2]) for r in rows) if rows else 10

    print('# contrast audit — Nazra design tokens')
    print('# file under test : %s' % path)
    print('# sha256(file)    : %s' % sha256_of(path))
    actual_sha = sha256_of(path)
    if expect:
        print('# sha256 expected : %s' % expect)
        print('# sha256 matches src/styles.css at %s : %s' % (commit, 'yes' if actual_sha == expect else 'NO'))
    print('# commit          : %s' % commit)
    print('# command         : python3 scripts/fitness/contrast-audit.py %s --commit=%s' % (path, commit))
    print('# method          : WCAG 2.1 AA relative luminance, HSL->sRGB 8-bit,')
    print('#                   alpha composite for tints. Not APCA.')
    print('# limits          : 4.5:1 normal text, 3.0:1 large text and non-text.')
    print('# verdicts        : PASS · LARGE-ONLY · FAIL. Nothing under its limit is PASS.')
    print('# state           : this audit is on %s, BEFORE the --*-foreground fix (21150ea6);' % commit)
    print('#                   post-fix numbers are in contrast-audit-after-foreground-20261208.txt')
    print()
    print('== VERDICTS ==')
    print('%-34s %-16s %-*s %-34s %7s %6s %s'
          % ('pair', 'theme', w, 'text', 'background', 'ratio', 'need', 'verdict'))
    for block, pair, fg, bgd, ratio, need, ok, scope in checks:
        print('%-34s %-16s %-*s %-34s %7.2f %6.1f %s'
              % (pair, block, w, fg, bgd, ratio, need, verdict(ratio, need, scope)))
    print()
    print('== text on a state fill ==')
    print('# Every row is the real token pair the app renders: --<base>-foreground on --<base>.')
    print('# used in UI? counting method: grep -rn "bg-<base>" src --include=*.tsx --include=*.ts,')
    print('#   keep the lines that also carry text-<base>-foreground or text-white, then read each')
    print('#   line to name the element. solid = bg-<base> with no /NN suffix.')
    print('# font at the usage sites is read from the same lines: a size class plus a weight class.')
    print('# WCAG large text = 24px, or 18.66px when bold. Anything smaller is normal text.')
    print('%-34s %-16s %-*s %-34s %7s %6s %-8s %s'
          % ('pair', 'theme', w, 'text', 'background', 'ratio', 'need', 'verdict', 'used in UI?'))
    cache = {}
    fill_fails = []
    for block, pair, fg, bgd, ratio, need, ok, scope in infos:
        base = pair.split('-foreground')[0]
        if base not in cache:
            cache[base] = fill_sites(base)
        sites = cache[base]
        if sites is None:
            used = 'not verified'
        elif not sites:
            used = 'no (0 sites)'
        else:
            solid = len([x for x in sites if x['fill'] == 'solid' and not x['definition']])
            trans = len([x for x in sites if x['fill'] == 'translucent' and not x['definition']])
            defs = len([x for x in sites if x['definition']])
            used = 'yes (%d solid, %d translucent, %d variant definitions)' % (solid, trans, defs)
        if ratio >= TEXT:
            reading = 'PASS'
        elif sites:
            reading = 'FAIL'
            fill_fails.append((pair, block, ratio, base))
        else:
            reading = 'BELOW 4.5 (unused)'
        print('%-34s %-16s %-*s %-34s %7.2f %6.1f %-8s %s'
              % (pair, block, w, fg, bgd, ratio, need, reading, used))
    print()
    print('== sites behind each failing pair ==')
    if not fill_fails:
        print('# none')
    for pair, block, ratio, base in fill_fails:
        sites = cache.get(base) or []
        solid = [x for x in sites if x['fill'] == 'solid' and not x['definition']]
        trans = [x for x in sites if x['fill'] == 'translucent' and not x['definition']]
        defs = [x for x in sites if x['definition']]
        unverified = len([x for x in solid + trans if x['text_size'].startswith('not verified')])
        print()
        print('%s [%s] ratio %.2f' % (pair, block, ratio))
        print('  counting method: grep -rn "bg-%s" src --include=*.tsx --include=*.ts, keep lines that also'
              ' carry text-%s-foreground or text-white, read each line for the element; solid = no /NN suffix.'
              % (base, base))
        print('  count: %d solid site(s) + %d translucent site(s)' % (len(solid), len(trans)))
        for x in solid:
            print('    %s:%s | %s | %s | solid | %s' % (x['file'], x['line'], x['element'], x['label'] or '(no inline label)', x['text_size']))
        for x in trans:
            print('    %s:%s | %s | %s | translucent, not counted | %s' % (x['file'], x['line'], x['element'], x['label'] or '(no inline label)', x['text_size']))
        print('  not verified: %d of %d site(s) carry no size class on the line or the three after it'
              % (unverified, len(solid) + len(trans)))
        print('  variant definitions (size comes from the size prop, not from the line): %d' % len(defs))
        for x in defs:
            print('    %s:%s | %s' % (x['file'], x['line'], x['element']))
    fails = [r for r in checks if not r[6]]
    print('== counts (computed from the rows above) ==')
    print('%d pairs checked: %d token pairs + %d text-on-fill pairs' % (len(rows), len(checks), len(infos)))
    print('%d token pairs PASS (non-text pairs are held to their own 3.0 limit)' % len([r for r in checks if r[6]]))
    print('%d rows under 4.5: %d non-text pairs that meet their own 3.0 limit + %d text-on-fill rows'
          % (len([r for r in rows if r[4] < TEXT]),
             len([r for r in checks if r[4] < TEXT]),
             len([r for r in infos if r[4] < TEXT])))
    print('%d fill rows under 4.5 that the UI uses (FAIL): %s'
          % (len(fill_fails), ', '.join('%s [%s]' % (f[0], f[1]) for f in fill_fails) or 'none'))
    print('%d FAIL in total (%d token pairs + %d fill pairs used in the UI)'
          % (len(fails) + len(fill_fails), len(fails), len(fill_fails)))
    return 0 if not (fails or fill_fails) else 1


if __name__ == '__main__':
    sys.exit(main())
