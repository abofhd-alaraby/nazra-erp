/**
 * Admin section palette — the 13 colours of the admin dashboard's
 * quick-access tiles (approved 22 Dec 2026).
 *
 * The values live in `src/styles.css` as `--section-<slug>-*` tokens, one group
 * per section, so a theme change moves them from one place. This module only
 * maps a tile's route to its tokens; no screen carries a literal colour.
 *
 *   square  the section colour at 10% over the tile surface (the icon square)
 *   icon    the section colour, stepped for contrast in each theme
 *
 * The tile's own surface, border and label stay neutral: they read the shared
 * background / border / foreground tokens, not these.
 */
export interface SectionPalette {
  /** CSS value for the icon square's background. */
  square: string;
  /** CSS value for the icon's colour. */
  icon: string;
}

const tokens = (slug: string): SectionPalette => ({
  // -soft holds a color-mix(), which is already a colour; -icon holds an HSL
  // triplet like every token in styles.css, so it needs hsl() around it.
  square: `var(--section-${slug}-soft)`,
  icon: `hsl(var(--section-${slug}-icon))`,
});

/**
 * What a tile draws when its route is missing from the map: the neutral
 * surface and ink, so a renamed route loses its colour instead of crashing
 * the screen. A unit test keeps the map in step with the dashboard, so this
 * is a safety net, not a path anyone should see.
 */
export const fallbackSectionPalette: SectionPalette = {
  square: 'hsl(var(--muted))',
  icon: 'hsl(var(--muted-foreground))',
};

/** Route of an admin section → its palette tokens. */
export const adminSectionPalette: Record<string, SectionPalette> = {
  '/admin/roles': tokens('roles'),
  '/admin/permissions': tokens('permissions'),
  '/admin/customizations': tokens('customizations'),
  '/admin/user-management': tokens('user-management-center'),
  '/admin/users': tokens('users'),
  '/admin/activity-log': tokens('activity-log'),
  '/admin/role-limits': tokens('role-limits'),
  '/admin/export-templates': tokens('export-templates'),
  '/admin/backup': tokens('backup'),
  '/admin/tenants': tokens('tenants'),
  '/admin/approval-chains': tokens('approval-chains'),
  '/admin/metrics': tokens('metrics'),
  '/admin/sod-rules': tokens('sod-rules'),
};

/** The palette for a tile's route, or the neutral fallback. */
export const sectionPaletteFor = (href: string): SectionPalette =>
  adminSectionPalette[href] ?? fallbackSectionPalette;
