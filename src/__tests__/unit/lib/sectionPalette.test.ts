import { describe, it, expect } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  adminSectionPalette,
  fallbackSectionPalette,
  sectionPaletteFor,
} from "@/lib/sectionPalette";

/**
 * The palette is 13 routes → two CSS variables each. The values live in
 * `src/styles.css`; this test is what keeps the two files in step, so a tile
 * can never point at a token nobody declared (it would render colourless).
 */
const css = readFileSync(resolve(process.cwd(), "src/styles.css"), "utf8");
// Anchored on the rule lines themselves: the theme names also appear in the
// file's header comment, and a plain indexOf finds that first.
const darkStart = css.indexOf("\n  .dark {");
const hcStart = css.indexOf('\n  [data-theme="high-contrast"] {');
const baseStart = css.indexOf("\n  html {");
const rootBlock = css.slice(css.indexOf(":root {"), darkStart);
const darkBlock = css.slice(darkStart, hcStart);
const hcBlock = css.slice(hcStart, baseStart);

const dashboard = readFileSync(
  resolve(process.cwd(), "src/pages/admin/AdminDashboard.tsx"),
  "utf8",
);
// Both quote styles: the source is formatted, the hrefs are not the subject.
const tileHrefs = [...dashboard.matchAll(/href: ['"]([^'"]+)['"]/g)].map(
  (m) => m[1],
);

/** The approved palette, as the hex the designer signed off. */
const approved = {
  roles: ["#8E51FF", "#7A33FF", "#9F6CFF", "#5400EF"],
  permissions: ["#009689", "#00776D", "#009C8F", "#005B53"],
  customizations: ["#F59E0B", "#966006", "#F59E0B", "#744B05"],
  "user-management-center": ["#FB64B6", "#CF0573", "#FB64B6", "#A10459"],
  users: ["#00C951", "#007B32", "#00C951", "#006027"],
  "activity-log": ["#7C86FF", "#4553FF", "#7C86FF", "#1123FF"],
  "role-limits": ["#00D492", "#007C56", "#00D492", "#005F41"],
  "export-templates": ["#00A6F4", "#0071A6", "#00A6F4", "#00567F"],
  backup: ["#00D3F2", "#00788A", "#00D3F2", "#005D6B"],
  tenants: ["#FF6900", "#B34900", "#FF6900", "#8A3900"],
  "approval-chains": ["#E12AFB", "#B304CB", "#E12AFB", "#8A039D"],
  metrics: ["#7CCF00", "#497900", "#7CCF00", "#375C00"],
  "sod-rules": ["#FF6467", "#D80004", "#FF6467", "#A90003"],
};

const triplet = (block: string, name: string) => {
  const m = new RegExp(
    `^\\s*${name}: ([0-9.]+) ([0-9.]+)% ([0-9.]+)%;`,
    "m",
  ).exec(block);
  return m
    ? ([Number(m[1]), Number(m[2]), Number(m[3])] as [number, number, number])
    : null;
};

/** HSL triplet → #RRGGBB, the way the browser resolves hsl(var(--…)). */
const toHex = ([h, s, l]: [number, number, number]) => {
  const sn = s / 100;
  const ln = l / 100;
  const k = (n: number) => (n + h / 30) % 12;
  const a = sn * Math.min(ln, 1 - ln);
  const f = (n: number) =>
    ln - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)));
  return (
    "#" +
    [f(0), f(8), f(4)]
      .map((v) =>
        Math.round(v * 255)
          .toString(16)
          .padStart(2, "0")
          .toUpperCase(),
      )
      .join("")
  );
};

/** An HSL triplet stores the colour, so a channel may sit up to 3/255 off the hex. */
const expectHexClose = (got: string, want: string, where: string) => {
  const ch = (h: string) =>
    [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
  const [g, w] = [ch(got), ch(want)];
  const delta = Math.max(...g.map((v, i) => Math.abs(v - w[i])));
  expect(delta, `${where}: ${got} vs ${want}`).toBeLessThanOrEqual(3);
};

const declared = (block: string, name: string) =>
  new RegExp(`^\\s*${name}:`, "m").test(block);

describe("adminSectionPalette", () => {
  it("matches the routes the dashboard actually renders", () => {
    expect(tileHrefs.length).toBe(13);
    expect([...tileHrefs].sort()).toEqual(
      Object.keys(adminSectionPalette).sort(),
    );
  });

  it("hands the component a real colour, not a bare token value", () => {
    // The palette tokens are HSL triplets (`261 100% 60%`), which is not a
    // colour on its own: `color: var(--section-roles-icon)` silently does
    // nothing and the icon inherits the label's ink. Every value the component
    // puts in `style` must be a colour expression.
    for (const [route, palette] of Object.entries(adminSectionPalette)) {
      expect(palette.icon, `${route}: icon`).toMatch(
        /^hsl\(var\(--section-[a-z0-9-]+-icon\)\)$/,
      );
      expect(palette.square, `${route}: square`).toMatch(
        /^var\(--section-[a-z0-9-]+-soft\)$/,
      );
    }
    // -soft holds a color-mix(), so the @theme mapping must not wrap it in hsl().
    for (const slug of Object.keys(approved)) {
      expect(css).toContain(
        `--color-section-${slug}-soft: var(--section-${slug}-soft);`,
      );
      expect(css).not.toContain(
        `--color-section-${slug}-soft: hsl(var(--section-${slug}-soft));`,
      );
      expect(css).toContain(
        `--color-section-${slug}-icon: hsl(var(--section-${slug}-icon));`,
      );
    }
  });

  it("falls back to the neutral palette instead of crashing on an unknown route", () => {
    expect(sectionPaletteFor("/admin/roles")).toBe(
      adminSectionPalette["/admin/roles"],
    );
    expect(sectionPaletteFor("/admin/renamed-section")).toBe(
      fallbackSectionPalette,
    );
  });

  it("renders the approved colour for every section in every mode", () => {
    for (const [slug, [base, light, dark, hc]] of Object.entries(approved)) {
      const baseTriplet = triplet(rootBlock, `--section-${slug}`);
      expect(baseTriplet, `${slug}: base`).not.toBeNull();
      expectHexClose(toHex(baseTriplet!), base, `${slug}: base`);

      for (const [block, want, label] of [
        [rootBlock, light, "light"],
        [darkBlock, dark, "dark"],
        [hcBlock, hc, "high contrast"],
      ] as const) {
        const t = triplet(block as string, `--section-${slug}-icon`);
        expect(t, `${slug}: ${label} icon`).not.toBeNull();
        expectHexClose(toHex(t!), want, `${slug}: ${label} icon`);
      }
    }
  });

  it("covers the 13 admin sections, one entry per route", () => {
    const routes = Object.keys(adminSectionPalette);
    expect(routes).toHaveLength(13);
    expect(new Set(routes).size).toBe(13);
    for (const route of routes) expect(route.startsWith("/admin/")).toBe(true);
  });

  it("points every tile at a section token pair declared in styles.css", () => {
    for (const [route, palette] of Object.entries(adminSectionPalette)) {
      const square = /^var\((--section-[a-z0-9-]+-soft)\)$/.exec(
        palette.square,
      );
      const icon = /^hsl\(var\((--section-[a-z0-9-]+-icon)\)\)$/.exec(
        palette.icon,
      );

      expect(
        square,
        `${route} square must be a --section-*-soft token`,
      ).not.toBeNull();
      expect(
        icon,
        `${route} icon must be hsl(var(--section-*-icon))`,
      ).not.toBeNull();

      const slug = square![1].replace(/^--section-/, "").replace(/-soft$/, "");
      expect(icon![1]).toBe(`--section-${slug}-icon`);

      expect(
        declared(rootBlock, `--section-${slug}-soft`),
        `${slug}: soft token`,
      ).toBe(true);
      expect(
        declared(rootBlock, `--section-${slug}-icon`),
        `${slug}: icon token`,
      ).toBe(true);
    }
  });

  it("restates every icon step in dark and high contrast", () => {
    for (const palette of Object.values(adminSectionPalette)) {
      // The component wraps the triplet in hsl(), so read the token name out of
      // the expression instead of expecting a bare var().
      const name = /(--section-[a-z0-9-]+-icon)/.exec(palette.icon)![1];
      expect(declared(darkBlock, name), `dark: ${name}`).toBe(true);
      expect(declared(hcBlock, name), `high contrast: ${name}`).toBe(true);
    }
  });

  it("keeps the dark icon overrides pointing at declared tokens", () => {
    const overrides = [
      ...darkBlock.matchAll(/^\s*(--section-[a-z0-9-]+-icon):/gm),
    ].map((m) => m[1]);
    expect(overrides.length).toBeGreaterThan(0);
    for (const name of overrides) expect(declared(rootBlock, name)).toBe(true);
  });
});
