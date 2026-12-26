/**
 * Single source of truth for the public site address.
 *
 * Everything public reads the address from here: the canonical link, the
 * Open Graph / Twitter meta and the JSON-LD block in `src/routes/__root.tsx`,
 * the per-route SEO manager (`src/hooks/useSeo.ts`), the OG-image helpers
 * (`src/lib/seo/ogImage.ts`), and the generated `public/sitemap.xml` plus the
 * `Sitemap:` line in `public/robots.txt` and the published-app link in
 * `public/llms.txt` (both written by `scripts/generate-sitemap.ts`).
 *
 * To move the site to another host, change `SITE_URL` here — nothing else.
 */
export const SITE_URL = "https://nazra-erp.pages.dev";

/** Brand share image, served from this site so link previews never depend on another host. */
export const OG_IMAGE_PATH = "/og-image.jpg";
export const OG_IMAGE = `${SITE_URL}${OG_IMAGE_PATH}`;

/** Absolute URL for a site path: `absoluteUrl("/landing")`, `absoluteUrl("/")`. */
export function absoluteUrl(path = "/"): string {
  return `${SITE_URL}${path.startsWith("/") ? path : `/${path}`}`;
}
