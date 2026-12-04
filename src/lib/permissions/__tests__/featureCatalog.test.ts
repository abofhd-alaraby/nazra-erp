import { describe, expect, it } from "vitest";
import {
  buildItems,
  buildDocs,
  countRows,
  GROUP_ORDER,
  type CatalogRow,
} from "../featureCatalog";
import { SECTIONS, type SectionKey } from "../sections";
import { LIVE_CATALOG_43 } from "./catalogLive43";

const row = (
  key: string,
  enforcement: CatalogRow["enforcement"],
  sort_order = 1,
): CatalogRow => ({
  key,
  section: key.split(".")[0],
  label_ar: key,
  group_key: "extra",
  sensitive: false,
  enforcement,
  sort_order,
});

describe("catalog badges come from each row's own enforcement, by key", () => {
  const cat = [
    row("invoices.export", "app", 1),
    row("invoices.apply_discount", "trigger", 2),
    row("invoices.print", "app", 3),
    row("invoices.approve", "trigger", 4),
  ];
  const items = buildItems(cat).invoices;
  const lvl = (k: string) => items.find((i) => i.id === k)?.level;
  it("maps each key", () => {
    expect(lvl("invoices.print")).toBe("off");
    expect(lvl("invoices.export")).toBe("off");
    expect(lvl("invoices.apply_discount")).toBe("on");
  });
  it("keeps approve out of the section list and in the approval table", () => {
    expect(items.find((i) => i.id === "invoices.approve")).toBeUndefined();
    expect(buildDocs(cat).map((d) => d.key)).toEqual(["invoices.approve"]);
  });
  it("is independent of row order", () => {
    const rev = buildItems([...cat].reverse()).invoices;
    expect(rev.find((i) => i.id === "invoices.print")?.level).toBe("off");
    expect(rev.find((i) => i.id === "invoices.apply_discount")?.level).toBe(
      "on",
    );
  });
});

describe("one counter for the whole screen, on the measured 43-row catalog", () => {
  const items = buildItems(LIVE_CATALOG_43);
  const docs = buildDocs(LIVE_CATALOG_43);
  const docBySection: Partial<Record<string, string>> = {};
  docs.forEach((d) => (docBySection[d.section] = d.key));
  const allOn = () => true;
  const allOff = () => false;
  const count = (s: SectionKey, isOn: (id: string) => boolean) =>
    countRows(items[s], docBySection[s], isOn);

  it("the live catalog is 43 rows in 11 sections", () => {
    expect(LIVE_CATALOG_43.length).toBe(43);
    expect(new Set(LIVE_CATALOG_43.map((r) => r.section)).size).toBe(11);
  });

  it("invoices: 4 section actions + 14 catalog rows = 18 rows, one counter", () => {
    const cat = LIVE_CATALOG_43.filter((r) => r.section === "invoices").length;
    expect(cat).toBe(14);
    // 17 items: the 4 actions + 13 catalog rows, because invoices.approve is the approval row
    expect(items.invoices.length).toBe(17);
    expect(count("invoices", allOn)).toEqual({ on: 18, total: 18 });
    expect(count("invoices", allOff)).toEqual({ on: 0, total: 18 });
    // the approval row is one of the 18, so approving alone reads 1 من 18
    expect(count("invoices", (id) => id === "invoices.approve")).toEqual({
      on: 1,
      total: 18,
    });
  });

  it("every section total is 4 actions + its catalog rows", () => {
    SECTIONS.forEach((s) => {
      const cat = LIVE_CATALOG_43.filter((r) => r.section === s.key).length;
      expect(count(s.key, allOn)).toEqual({ on: 4 + cat, total: 4 + cat });
    });
  });

  it("the user counter is the sum of the same pairs: 4 × 18 + 43 = 115", () => {
    const sum = SECTIONS.reduce(
      (a, s) => {
        const c = count(s.key, allOn);
        return { on: a.on + c.on, total: a.total + c.total };
      },
      { on: 0, total: 0 },
    );
    expect(sum).toEqual({ on: 115, total: 115 });
    expect(sum.total).toBe(4 * SECTIONS.length + LIVE_CATALOG_43.length);
  });

  it("the group rows add up to the user counter", () => {
    const g = GROUP_ORDER.reduce(
      (a, grp) => {
        const c = grp.sections.reduce(
          (b, s) => {
            const x = count(s, allOn);
            return { on: b.on + x.on, total: b.total + x.total };
          },
          { on: 0, total: 0 },
        );
        return { on: a.on + c.on, total: a.total + c.total };
      },
      { on: 0, total: 0 },
    );
    expect(g).toEqual({ on: 115, total: 115 });
  });
});
