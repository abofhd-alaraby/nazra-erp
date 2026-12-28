/**
 * Section permissions as a pure decision.
 *
 * `useSectionAccess` is the React face of this file: it fetches the rows and
 * hands them here. Keeping the decision pure lets the route guard's rules be
 * tested without a browser, a session or a database.
 */

export interface SectionAccess {
  section: string;
  can_view: boolean;
  can_create: boolean;
  can_edit: boolean;
  can_delete: boolean;
}

export type SectionAction = 'view' | 'create' | 'edit' | 'delete';

export interface SectionAllowedInput {
  /** The caller's effective rows, as returned by `my_section_access`. */
  rows: SectionAccess[];
  /** True when the caller holds the system admin role. */
  isAdmin: boolean;
  /** Section key to check; null/undefined when the route has no section. */
  section: string | null | undefined;
  action?: SectionAction;
}

/**
 * Whether the caller may perform `action` on `section`.
 *
 * A missing section key is never permission. It used to mean "this page has no
 * section, so let it through", which silently opened every route that was not
 * in the map — a page added to the app was reachable by every signed-in user
 * until someone remembered to map it. Pages that are genuinely open to any
 * signed-in user now say so in the route inventory (`kind: 'open'`), and this
 * function answers false for a missing key, so an unclassified route cannot
 * inherit permission by accident.
 */
export function sectionAllowed({
  rows,
  isAdmin,
  section,
  action = 'view',
}: SectionAllowedInput): boolean {
  if (!section) return false;
  if (isAdmin) return true;
  const row = rows.find((r) => r.section === section);
  if (!row) return false;
  switch (action) {
    case 'view':
      return row.can_view === true;
    case 'create':
      return row.can_create === true;
    case 'edit':
      return row.can_edit === true;
    case 'delete':
      return row.can_delete === true;
    default:
      return false;
  }
}
