import { describe, it, expect } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { adminSectionPalette } from '@/lib/sectionPalette';

/**
 * The palette is 13 routes → two CSS variables each. The values live in
 * `src/styles.css`; this test is what keeps the two files in step, so a tile
 * can never point at a token nobody declared (it would render colourless).
 */
const css = readFileSync(resolve(process.cwd(), 'src/styles.css'), 'utf8');
const rootBlock = css.slice(css.indexOf(':root {'), css.indexOf('.dark {'));
const darkBlock = css.slice(css.indexOf('.dark {'), css.indexOf('[data-theme="high-contrast"]'));
const hcBlock = css.slice(css.indexOf('[data-theme="high-contrast"]'), css.indexOf('html { direction'));

const declared = (block: string, name: string) =>
  new RegExp(`^\\s*${name}:`, 'm').test(block);

describe('adminSectionPalette', () => {
  it('covers the 13 admin sections, one entry per route', () => {
    const routes = Object.keys(adminSectionPalette);
    expect(routes).toHaveLength(13);
    expect(new Set(routes).size).toBe(13);
    for (const route of routes) expect(route.startsWith('/admin/')).toBe(true);
  });

  it('points every tile at a section token pair declared in styles.css', () => {
    for (const [route, palette] of Object.entries(adminSectionPalette)) {
      const square = /^var\((--section-[a-z0-9-]+-soft)\)$/.exec(palette.square);
      const icon = /^var\((--section-[a-z0-9-]+-icon)\)$/.exec(palette.icon);

      expect(square, `${route} square must be a --section-*-soft token`).not.toBeNull();
      expect(icon, `${route} icon must be a --section-*-icon token`).not.toBeNull();

      const slug = square![1].replace(/^--section-/, '').replace(/-soft$/, '');
      expect(icon![1]).toBe(`--section-${slug}-icon`);

      expect(declared(rootBlock, `--section-${slug}-soft`), `${slug}: soft token`).toBe(true);
      expect(declared(rootBlock, `--section-${slug}-icon`), `${slug}: icon token`).toBe(true);
    }
  });

  it('restates every icon step in dark and high contrast', () => {
    for (const palette of Object.values(adminSectionPalette)) {
      const name = /^var\((--section-[a-z0-9-]+-icon)\)$/.exec(palette.icon)![1];
      expect(declared(darkBlock, name), `dark: ${name}`).toBe(true);
      expect(declared(hcBlock, name), `high contrast: ${name}`).toBe(true);
    }
  });

  it('keeps the dark icon overrides pointing at declared tokens', () => {
    const overrides = [...darkBlock.matchAll(/^\s*(--section-[a-z0-9-]+-icon):/gm)].map((m) => m[1]);
    expect(overrides.length).toBeGreaterThan(0);
    for (const name of overrides) expect(declared(rootBlock, name)).toBe(true);
  });
});
