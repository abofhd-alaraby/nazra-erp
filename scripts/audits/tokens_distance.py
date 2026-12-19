"""Inventory of Tailwind palette classes in the batch-A candidate files, with the
nearest token per class and its colour distance (CIE76 dE in sRGB Lab)."""
import re, json, math, os, sys, collections

ROOT = "/tmp/nazra"
THEME = os.path.join(ROOT, "node_modules/tailwindcss/theme.css")
STYLES = os.path.join(ROOT, "src/styles.css")

FAMILIES = "slate gray zinc neutral stone red orange amber yellow lime green emerald teal cyan sky blue indigo violet purple fuchsia pink rose".split()
PROPS = "bg text border ring fill stroke from via to divide outline shadow accent caret decoration placeholder ring-offset".split()

PAL = re.compile(r"\b(?:bg|text|border|ring|fill|stroke|from|via|to|divide|outline|shadow|accent|caret|decoration|placeholder|ring-offset)-(?:%s)-(\d{2,3})(?:/(\d+))?\b" % "|".join(FAMILIES))
PAL_FULL = re.compile(r"\b((?:bg|text|border|ring|fill|stroke|from|via|to|divide|outline|shadow|accent|caret|decoration|placeholder|ring-offset)-(?:%s)-(\d{2,3}))(?:/(\d+))?\b" % "|".join(FAMILIES))

def parse_palette():
    out = {}
    for line in open(THEME, encoding="utf-8"):
        m = re.match(r"\s*--color-([a-z]+)-(\d{2,3}):\s*oklch\(([\d.]+)%\s+([\d.]+)\s+([\d.]+)\)", line)
        if m:
            fam, shade = m.group(1), m.group(2)
            if fam in FAMILIES:
                out[f"{fam}-{shade}"] = (float(m.group(3)) / 100, float(m.group(4)), float(m.group(5)))
    return out

def oklch_to_srgb(L, C, h):
    a = C * math.cos(math.radians(h)); b = C * math.sin(math.radians(h))
    l_ = L + 0.3963377774 * a + 0.2158037573 * b
    m_ = L - 0.1055613458 * a - 0.0638541728 * b
    s_ = L - 0.0894841775 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    bb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    def enc(x):
        x = max(0.0, min(1.0, x))
        return 12.92 * x if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055
    return tuple(round(enc(v) * 255) for v in (r, g, bb))

def hsl_to_srgb(h, s, l):
    h = h % 360; s /= 100; l /= 100
    c = (1 - abs(2 * l - 1)) * s
    x = c * (1 - abs((h / 60) % 2 - 1))
    m = l - c / 2
    r, g, b = [(c, x, 0), (x, c, 0), (0, c, x), (0, x, c), (x, 0, c), (c, 0, x)][int(h // 60) % 6]
    return tuple(round((v + m) * 255) for v in (r, g, b))

def to_lab(rgb):
    def lin(v):
        v /= 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = map(lin, rgb)
    X = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
    Y = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 1.0
    Z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
    def f(t):
        return t ** (1 / 3) if t > 0.008856 else 7.787 * t + 16 / 116
    fx, fy, fz = f(X), f(Y), f(Z)
    return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))

def dE(c1, c2):
    a, b = to_lab(c1), to_lab(c2)
    return math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))

def parse_tokens():
    css = open(STYLES, encoding="utf-8").read()
    def block(sel):
        i = css.index(sel)
        j = css.index("{", i)
        depth = 0
        for k in range(j, len(css)):
            if css[k] == "{": depth += 1
            elif css[k] == "}":
                depth -= 1
                if depth == 0:
                    return css[j + 1:k]
        return ""
    out = {}
    for name, sel in [("light", "  :root {"), ("dark", "  .dark {"), ("hc", '  [data-theme="high-contrast"] {')]:
        body = block(sel)
        toks = {}
        for m in re.finditer(r"--([a-z0-9-]+):\s*([\d.]+)\s+([\d.]+)%\s+([\d.]+)%\s*;", body):
            toks[m.group(1)] = (float(m.group(2)), float(m.group(3)), float(m.group(4)))
        out[name] = toks
    return out

if __name__ == "__main__":
    pal = parse_palette()
    toks = parse_tokens()
    print("palette entries:", len(pal))
    print("light tokens:", len(toks["light"]), "dark:", len(toks["dark"]), "hc:", len(toks["hc"]))
    # sample: distance of each family/shade to the status tokens in light and dark
    for shade in ["50", "100", "200", "300", "400", "500", "600", "700", "800", "900"]:
        row = []
        for fam, token in [("emerald", "success"), ("green", "success"), ("amber", "warning"), ("red", "destructive"), ("blue", "primary"), ("slate", "muted-foreground")]:
            key = f"{fam}-{shade}"
            if key not in pal: continue
            c = oklch_to_srgb(*pal[key])
            tl = toks["light"].get(token); td = toks["dark"].get(token)
            dl = dE(c, hsl_to_srgb(*tl)) if tl else None
            dd = dE(c, hsl_to_srgb(*td)) if td else None
            row.append(f"{fam}-{shade}->{token} dE(L={dl:.0f},D={dd:.0f})" if dl is not None and dd is not None else f"{fam}-{shade} n/a")
        print(" | ".join(row))

ROLE_TOKENS = {
    "text": ["primary-text","success-text","warning-text","info-text","destructive-text","muted-foreground","foreground","primary","success","warning","info","destructive","violet-text"],
    "bg": ["primary","success","warning","info","destructive","muted","secondary","accent","card","primary-soft"],
    "border": ["border","border-strong","primary","success","warning","info","destructive","input"],
    "ring": ["ring","primary","destructive"],
}
FAMILY_ROLE = {
    "emerald":"success","green":"success","teal":"success","lime":"success",
    "red":"destructive","rose":"destructive",
    "blue":"primary","sky":"primary","indigo":"primary","cyan":"info",
    "amber":"warning","yellow":"warning","orange":"warning",
    "slate":"neutral","gray":"neutral","zinc":"neutral","neutral":"neutral","stone":"neutral",
}
