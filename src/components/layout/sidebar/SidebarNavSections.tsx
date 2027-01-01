import { memo } from "react";
import { useSidebarCounts } from "@/hooks/useSidebarCounts";
import {
  DndContext,
  closestCenter,
  KeyboardSensor,
  PointerSensor,
  useSensor,
  useSensors,
  DragEndEvent,
} from "@dnd-kit/core";
import {
  arrayMove,
  SortableContext,
  sortableKeyboardCoordinates,
  verticalListSortingStrategy,
} from "@dnd-kit/sortable";
import { sectionsFor, sectionIconColors, type NavLeaf } from "@/lib/navTree";
import NavItemWithBadge from "@/components/sidebar/NavItemWithBadge";
import { useSectionAccess } from "@/hooks/useSectionAccess";
import { classifyRoute } from "@/lib/navSectionMap";
import DraggableNavSection from "@/components/sidebar/DraggableNavSection";
import { prefetchGroup } from "@/lib/prefetch";

// Sidebar section ids match the route-group keys defined in `prefetch.ts`,
// so we can hand the section id straight to `prefetchGroup` when the user
// opens it OR even hovers the section header. The 'sales' sidebar section
// maps to the daily-path 'sales-core' chunk; the affinity rule in
// prefetch.ts then quietly warms 'sales-ops' in a later idle slot.
const SECTION_TO_GROUP: Record<string, string> = {
  sales: "sales-core",
  inventory: "inventory",
  finance: "finance",
  // The 'system' section spans both workspace + settings chunks.
  system: "workspace",
};

export interface NavItem extends NavLeaf {
  countColor?: "default" | "destructive" | "warning" | "success" | "info";
}

export interface NavSection {
  id: string;
  title: string;
  icon: React.ElementType;
  color: string;
  bgColor: string;
  items: NavItem[];
}

export { sectionIconColors };

// Badge tone per count key, in this surface's own vocabulary.
const COUNT_COLOR: Record<string, NavItem["countColor"]> = {
  pendingQuotations: "info",
  pendingSalesOrders: "warning",
  pendingInvoices: "destructive",
  lowStockAlerts: "warning",
  pendingPurchaseOrders: "info",
  openTasks: "success",
  unreadNotifications: "info",
};

// The shared tree, as the desktop sidebar renders it.
export const defaultNavSections: NavSection[] = sectionsFor("desktop").map(
  (group) => ({
    ...group,
    items: group.items.map((item) => ({
      ...item,
      countColor: item.countKey ? COUNT_COLOR[item.countKey] : undefined,
    })),
  }),
);

interface SidebarNavSectionsProps {
  orderedSections: NavSection[];
  visibleSections: NavSection[];
  openSections: string[];
  collapsed: boolean;
  userRole: string | null;
  isSearching: boolean;
  isFavorite: (href: string) => boolean;
  toggleFavorite: (href: string, title: string) => void;
  toggleSection: (id: string) => void;
  onSectionDragEnd: (event: DragEndEvent) => void;
}

function SidebarNavSections({
  orderedSections,
  visibleSections,
  openSections,
  collapsed,
  userRole,
  isSearching,
  isFavorite,
  toggleFavorite,
  toggleSection,
  onSectionDragEnd,
}: SidebarNavSectionsProps) {
  const { data: counts } = useSidebarCounts();
  const { can: canSection } = useSectionAccess();

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 8 } }),
    useSensor(KeyboardSensor, {
      coordinateGetter: sortableKeyboardCoordinates,
    }),
  );

  // Two independent filters: the legacy role list, and the route inventory
  // (src/lib/navSectionMap.ts). A user only sees an item when both allow it.
  // An item whose route nobody classified is hidden, not shown and then refused.
  const filterItems = (items: NavItem[]) => {
    return items.filter((item) => {
      if (item.roles) {
        if (!userRole) return false;
        if (!item.roles.includes(userRole)) return false;
      }
      const route = classifyRoute(item.href);
      switch (route.kind) {
        case "unmapped":
          if (import.meta.env.DEV) {
            console.warn(
              "[SidebarNavSections] nav item is not classified in src/lib/navSectionMap.ts:",
              item.href,
            );
          }
          return false;
        case "admin":
          return userRole === "admin";
        case "section":
          return canSection(route.section, "view");
        default:
          return true;
      }
    });
  };

  const getCount = (item: NavItem) => {
    if (!item.countKey || !counts) return undefined;
    return counts[item.countKey as keyof typeof counts];
  };

  // Declarative match: handles `/accounting/journals/123` activating `/accounting/journals`.
  const isItemActive = (href: string) => {
    const path = typeof window !== "undefined" ? window.location.pathname : "";
    if (path === href) return true;
    if (href !== "/" && path.startsWith(href + "/")) return true;
    return false;
  };
  const isSectionActive = (items: NavItem[]) =>
    items.some((item) => isItemActive(item.href));

  return (
    <DndContext
      sensors={sensors}
      collisionDetection={closestCenter}
      onDragEnd={onSectionDragEnd}
    >
      <SortableContext
        items={visibleSections.map((s) => s.id)}
        strategy={verticalListSortingStrategy}
      >
        <nav className="space-y-2">
          {visibleSections.map((section) => {
            const filteredSectionItems = filterItems(section.items);
            if (filteredSectionItems.length === 0) return null;

            const isOpen = openSections.includes(section.id);
            const hasActiveItem = isSectionActive(filteredSectionItems);

            if (collapsed) {
              return (
                <div key={section.id} className="space-y-1">
                  {filteredSectionItems.map((item) => (
                    <NavItemWithBadge
                      key={item.href}
                      title={item.title}
                      href={item.href}
                      icon={item.icon}
                      count={getCount(item)}
                      countColor={item.countColor}
                      sectionColor={section.color}
                      sectionBgColor={section.bgColor}
                      collapsed={collapsed}
                      isFavorite={isFavorite(item.href)}
                      onToggleFavorite={toggleFavorite}
                    />
                  ))}
                </div>
              );
            }

            return (
              <DraggableNavSection
                key={section.id}
                id={section.id}
                title={section.title}
                icon={section.icon}
                color={section.color}
                bgColor={section.bgColor}
                isOpen={isOpen}
                onToggle={() => {
                  // Opening a section is a strong intent signal — warm the
                  // whole route group in the background so the FIRST click
                  // inside it is instant.
                  const group = SECTION_TO_GROUP[section.id];
                  if (group && !isOpen) prefetchGroup(group);
                  toggleSection(section.id);
                }}
                hasActiveItem={hasActiveItem}
                isDraggable={!isSearching}
              >
                {filteredSectionItems.map((item) => (
                  <NavItemWithBadge
                    key={item.href}
                    title={item.title}
                    href={item.href}
                    icon={item.icon}
                    count={getCount(item)}
                    countColor={item.countColor}
                    sectionColor={section.color}
                    sectionBgColor={section.bgColor}
                    collapsed={collapsed}
                    isFavorite={isFavorite(item.href)}
                    onToggleFavorite={toggleFavorite}
                  />
                ))}
              </DraggableNavSection>
            );
          })}
        </nav>
      </SortableContext>
    </DndContext>
  );
}

export default memo(SidebarNavSections);
