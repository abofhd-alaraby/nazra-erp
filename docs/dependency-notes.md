# Dependency notes

Decisions about packages that look wrong in `npm ls` but are not broken, and
about packages that were removed. Each entry says what was measured, not what
was assumed.

## `npm ls --all` reports `invalid` for 5 packages (2026-12-29)

`npm ls --all` exits 1 with `ELSPROBLEMS` and five `invalid` entries:

| package | installed | required by | range |
|---|---|---|---|
| `date-fns` | 4.4.0 | `react-day-picker@8.10.2` | `^2.28.0 \|\| ^3.0.0` |
| `yaml` | 1.10.3 | `vite@8.1.7` | `^2.4.2` |
| `ocache` | 0.1.5 | `h3@2.0.8` (under `nitro`) | `>=0.3.0` |
| `@emnapi/core` | 2.0.0-alpha.3 | `@napi-rs/wasm-runtime` | `^1.7.1 \|\| 2.0.0-beta.2 \|\| 2.0.0-beta.3` |
| `@emnapi/runtime` | 2.0.0-alpha.3 | `@napi-rs/wasm-runtime` | same |

**This is a stale range declaration, not a live defect.** `npm ci` succeeds,
and the paths we use are covered by tests that pass on the installed versions
(`src/components/ui/__tests__/calendar.test.tsx`,
`src/components/reports/__tests__/DateRangePicker.test.tsx`,
`src/components/shared/__tests__/AttachmentsSearch.date-filter.test.tsx`).

Upgrading `react-day-picker` to 9 is **cleanup, not a fix**, and it waits until
`AttachmentUploadForm` and `SalesReportsPage` are covered at component level.

`npm ls --all` is deliberately **not** a CI gate: a gate that starts red is a
gate people learn to ignore.

## `next-themes` removed (2026-12-29)

Referenced by one file (`src/components/ui/sonner.tsx`) for the toast colour,
and it declared `react` `^16.8 || ^17 || ^18`, which made `react@19` and
`react-dom@19` show as `invalid`. The toast now reads the `dark` class that
`ThemeProvider` writes on `<html>`. References after removal: 0.
