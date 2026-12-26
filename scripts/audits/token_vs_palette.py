"""Token vs palette: how many uses each side has, and what a value change costs.

Read-only analysis for the design-token decision (no edits to src/).
"""
import sys, re, os, json, collections

# Repo root from argv, so this runs from any checkout:
#   python3 scripts/audits/token_vs_palette.py <repo-root>
ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else os.getcwd()
sys.path.insert(0, os.path.join(ROOT, "scripts/audits"))
import tokens_distance as T
SRC = os.path.join(ROOT, "src")
pal = T.parse_palette()
toks = T.parse_tokens()
SURF = {"light": T.hsl_to_srgb(*toks["light"]["card"]), "dark": T.hsl_to_srgb(*toks["dark"]["card"])}

EXC = ("__tests__", "__demo__", "__integration__", "__fixtures__")

# family groups per semantic token
GROUPS = {
    "success":     {"families": ["emerald", "green", "teal", "lime"], "tokens": ["success", "success-text", "success-foreground"]},
    "warning":     {"families": ["amber", "yellow", "orange"],     "tokens": ["warning", "warning-text", "warning-foreground"]},
    "destructive": {"families": ["red", "rose"],                   "tokens": ["destructive", "destructive-text", "destructive-foreground"]},
    "primary":     {"families": ["blue", "indigo"],                "tokens": ["primary", "primary-text", "primary-foreground", "primary-soft"]},
    "info":        {"families": ["cyan", "sky"],                   "tokens": ["info", "info-text", "info-foreground"]},
    "muted":       {"families": ["slate", "gray", "zinc", "neutral", "stone"], "tokens": ["muted", "muted-foreground", "secondary", "border", "border-strong"]},
}

PROP = r"(?:bg|text|border|border-[xytrblse]|ring|ring-offset|fill|stroke|from|via|to|divide|outline|shadow|accent|caret|decoration|placeholder)"

def files():
    for root, dirs, names in os.walk(SRC):
        dirs[:] = [d for d in dirs if d not in ("node_modules",)]
        for n in sorted(names):
            if not n.endswith((".ts", ".tsx")): continue
            p = os.path.join(root, n); rel = os.path.relpath(p, ROOT).replace("\\", "/")
            if any(x in rel for x in EXC) or re.search(r"\.(test|spec)\.tsx?$", rel): continue
            if rel.startswith("src/ui/tokens/"): continue
            yield rel, open(p, encoding="utf-8", errors="ignore").read()

pal_re = {g: re.compile(r"(?<![\w-])" + PROP + r"-(" + "|".join(v["families"]) + r")-(\d{2,3})(?:/(\d+))?(?![\w-])")
          for g, v in GROUPS.items()}
tok_re = {g: re.compile(r"(?<![\w-])" + PROP + r"-(" + "|".join(sorted(v["tokens"], key=len, reverse=True)) + r")(?![\w-])")
          for g, v in GROUPS.items()}

result = {g: {"palette": collections.Counter(), "palette_files": collections.Counter(),
              "token": collections.Counter(), "token_files": collections.Counter()} for g in GROUPS}

for rel, txt in files():
    for g in GROUPS:
        for m in pal_re[g].finditer(txt):
            key = f"{m.group(1)}-{m.group(2)}" + (f"/{m.group(3)}" if m.group(3) else "")
            result[g]["palette"][key] += 1
            result[g]["palette_files"][rel] += 1
        for m in tok_re[g].finditer(txt):
            result[g]["token"][m.group(1)] += 1
            result[g]["token_files"][rel] += 1

def token_rgb(name, layer):
    v = toks[layer].get(name)
    return T.hsl_to_srgb(*v) if v else None

out = {}
for g, d in result.items():
    pal_total = sum(d["palette"].values()); tok_total = sum(d["token"].values())
    shades = d["palette"].most_common()
    top = shades[0][0] if shades else None
    # Scenario A: set the token to the most-used palette shade
    a = None
    if top:
        fam, shade = top.split("/")[0].split("-")
        rgb = T.oklch_to_srgb(*pal[f"{fam}-{shade}"])
        a = {"shade": f"{fam}-{shade}", "uses_of_that_shade": shades[0][1],
             "token_uses_that_move": tok_total,
             "dE": {layer: round(T.dE(rgb, token_rgb(g if g != "muted" else "muted-foreground", layer)), 1) for layer in ("light", "dark")}}
    # Scenario B: convert every palette use to the token (worst case per use)
    b = {"palette_uses_that_move": pal_total, "dE": {}}
    for layer in ("light", "dark"):
        ds = []
        for key, cnt in d["palette"].items():
            fam, shade = key.split("/")[0].split("-")
            rgb = T.oklch_to_srgb(*pal[f"{fam}-{shade}"])
            tgt = g if g != "muted" else "muted-foreground"
            tv = token_rgb(tgt, layer)
            if tv: ds.append((T.dE(rgb, tv), cnt))
        if ds:
            b["dE"][layer] = {
                "min": round(min(x[0] for x in ds), 1),
                "median": round(sorted(x[0] for x in ds)[len(ds) // 2], 1),
                "max": round(max(x[0] for x in ds), 1),
            }
    out[g] = {"palette_total": pal_total, "token_total": tok_total,
              "palette_files": len(d["palette_files"]), "token_files": len(d["token_files"]),
              "shades": shades[:10], "distinct_shades": len(d["palette"]),
              "scenario_A": a, "scenario_B": b,
              "token_breakdown": dict(d["token"].most_common())}

json.dump(out, open("/tmp/token_analysis.json", "w"), ensure_ascii=False, indent=1)
for g, v in out.items():
    print(f"\n== {g}: palette {v['palette_total']} in {v['palette_files']} files | token {v['token_total']} in {v['token_files']} files | {v['distinct_shades']} shades")
    print("   top shades:", v["shades"][:5])
    if v["scenario_A"]:
        a = v["scenario_A"]
        print(f"   A) set token = {a['shade']}: {a['token_uses_that_move']} token uses move, dE light {a['dE']['light']} / dark {a['dE']['dark']}; that shade covers {a['uses_of_that_shade']} palette uses")
    b = v["scenario_B"]["dE"]
    print(f"   B) convert palette: {v['scenario_B']['palette_uses_that_move']} uses move, dE light {b.get('light')} dark {b.get('dark')}")
    print("   token breakdown:", v["token_breakdown"])
