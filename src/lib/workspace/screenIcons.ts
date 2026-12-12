import { LayoutGrid } from "lucide-react";
import {
  adminNavItems,
  mobileQuickNavItems,
  navSections,
  type NavItem,
} from "@/lib/navigation";

/**
 * Screen icon for the tabs panel. It is read from the sidebar's own navigation
 * data, so a screen never declares its icon twice and a new screen picks up its
 * icon the moment it joins the sidebar.
 */
const iconByHref = new Map<string, React.ElementType>();

function collect(items: NavItem[]): void {
  for (const item of items) {
    if (item.icon && !iconByHref.has(item.href)) {
      iconByHref.set(item.href, item.icon);
    }
    if (item.children) collect(item.children);
  }
}

collect(navSections.flatMap((section) => section.items));
collect(adminNavItems);
collect(mobileQuickNavItems);

export function iconForPath(pathname: string): React.ElementType {
  const segments = pathname.split("/").filter(Boolean);
  const href = segments.length > 0 ? `/${segments[0]}` : "/";
  return iconByHref.get(href) ?? LayoutGrid;
}
