import { describe, expect, it } from "vitest";
import { buildItems, buildDocs, type CatalogRow } from "../featureCatalog";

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
