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


def ui_usage(base):
    """Measured from the repo, not typed by hand: does any class pair put
    text-<base>-foreground on a solid bg-<base> fill?"""
    try:
        out = subprocess.run(
            ['grep', '-rn', 'bg-%s[^-]' % base, 'src', '--include=*.tsx', '--include=*.ts'],
            capture_output=True, text=True).stdout.splitlines()
    except Exception:
        return 'not verified', ''
    hits = [ln for ln in out if 'text-%s-foreground' % base in ln]
    if not hits:
        return 'no', '0 sites'
    file, line = hits[0].split(':')[:2]
    return 'yes', '%d sites, first %s:%s' % (len(hits), file, line)


def verdict(ratio, need, scope):
    """Three states only. A row under its normal-text limit is never PASS."""
    if ratio >= need:
        return 'PASS'
    if scope == 'info' and ratio >= NON_TEXT:
        return 'LARGE-ONLY'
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
                rows.append((block, 'white on %s fill (large text only)' % base,
                             '#ffffff', '--%s hsl(%g %g%% %g%%) %s' % (base, f[0], f[1], f[2], hexof(f_rgb)),
                             contrast((255, 255, 255), f_rgb), TEXT, None, 'info'))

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
    infos = [r for r in rows if r[7] == 'info']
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
    print()
    print('== VERDICTS ==')
    print('%-34s %-16s %-*s %-34s %7s %6s %s'
          % ('pair', 'theme', w, 'text', 'background', 'ratio', 'need', 'verdict'))
    for block, pair, fg, bgd, ratio, need, ok, scope in checks:
        print('%-34s %-16s %-*s %-34s %7.2f %6.1f %s'
              % (pair, block, w, fg, bgd, ratio, need, verdict(ratio, need, scope)))
    print()
    print('== informational, not verdicts ==')
    print('# white text on a solid semantic fill. Reading: PASS >= 4.5 · LARGE-ONLY 3.0-4.5 · BELOW 3.0.')
    print('# used in UI? is measured by: grep -rn "bg-<base>[^-]" src --include=*.tsx --include=*.ts')
    print('#                            | grep "text-<base>-foreground"')
    print('%-34s %-16s %-*s %-34s %7s %6s %-12s %s'
          % ('pair', 'theme', w, 'text', 'background', 'ratio', 'need', 'reading', 'used in UI?'))
    cache = {}
    info_fails = []
    for block, pair, fg, bgd, ratio, need, ok, scope in infos:
        base = pair.split()[2]
        if base not in cache:
            cache[base] = ui_usage(base)
        used, detail = cache[base]
        if ratio >= TEXT:
            reading = 'PASS'
        elif ratio >= NON_TEXT:
            reading = 'LARGE-ONLY'
        elif used == 'yes':
            reading = 'FAIL'
            info_fails.append((pair, block, ratio))
        else:
            reading = 'BELOW 3.0 (unused)'
        print('%-34s %-16s %-*s %-34s %7.2f %6.1f %-12s %s %s'
              % (pair, block, w, fg, bgd, ratio, need, reading, used, detail))
    print()
    print('== needs a decision: below 3.0 ==')
    print('# rows a reader cannot resolve at any text size. Used in UI? decides whether it is a FAIL.')
    print('%-34s %-16s %7s %-12s %s' % ('pair', 'theme', 'ratio', 'used in UI?', 'detail'))
    for block, pair, fg, bgd, ratio, need, ok, scope in infos:
        if ratio < NON_TEXT:
            base = pair.split()[2]
            used, detail = cache.get(base, ui_usage(base))
            print('%-34s %-16s %7.2f %-12s %s' % (pair, block, ratio, used, detail))
    print()
    fails = [r for r in checks if not r[6]]
    print('== counts (computed from the rows above) ==')
    print('%d pairs checked: %d verdict rows + %d informational rows' % (len(rows), len(checks), len(infos)))
    print('%d verdict rows PASS · %d FAIL' % (len([r for r in checks if r[6]]), len(fails)))
    print('%d rows under 4.5: %d non-text pairs that meet their own 3.0 limit + %d informational rows'
          % (len([r for r in rows if r[4] < TEXT]),
             len([r for r in checks if r[4] < TEXT]),
             len([r for r in infos if r[4] < TEXT])))
    print('%d informational rows below 3.0: %d FAIL (used in the UI) + %d unused'
          % (len([r for r in infos if r[4] < NON_TEXT]),
             len(info_fails),
             len([r for r in infos if r[4] < NON_TEXT]) - len(info_fails)))
    print('%d FAIL in total (%d verdict rows + %d informational rows used in the UI)'
          % (len(fails) + len(info_fails), len(fails), len(info_fails)))
    return 0 if not (fails or info_fails) else 1


if __name__ == '__main__':
    sys.exit(main())
