import { describe, it, expect } from "vitest";
import { screenLabel } from "./screenLabels";

/** Every route file the app ships, so a new screen cannot reach the bar unnamed. */
const ROUTE_FILES = import.meta.glob("/src/routes/_app/**/*.tsx");

function routePathOf(file: string): string {
  const segments = file
    .replace("/src/routes/_app/", "")
    .replace(/\.tsx$/, "")
    .split("/")
    .flatMap((segment) => segment.split("."))
    .filter((segment) => segment && !segment.startsWith("_"));
  if (segments[segments.length - 1] === "index") segments.pop();
  return segments.length > 0 ? `/${segments.join("/")}` : "/";
}

describe("screenLabel", () => {
  it("names the screens the bar showed as raw paths", () => {
    expect(screenLabel("/quotes")).toBe("عروض الأسعار");
    expect(screenLabel("/credit-notes")).toBe("إشعارات دائنة");
    expect(screenLabel("/price-lists")).toBe("قوائم الأسعار");
    expect(screenLabel("/dashboard")).toBe("لوحة التحكم");
    expect(screenLabel("/")).toBe("لوحة التحكم");
  });

  it("names the screens the sidebar already labels", () => {
    expect(screenLabel("/invoices")).toBe("الفواتير");
    expect(screenLabel("/customers")).toBe("العملاء");
    expect(screenLabel("/suppliers")).toBe("الموردين");
  });

  it("falls back to the parent screen for a record route", () => {
    expect(screenLabel("/invoices/497")).toBe("الفواتير");
    expect(screenLabel("/admin/knowledge/anything")).toBe("المعرفة الهندسية");
  });

  it("never returns a path or an empty name", () => {
    for (const file of Object.keys(ROUTE_FILES)) {
      const path = routePathOf(file);
      const label = screenLabel(path);
      expect(label, path).not.toContain("/");
      expect(label.trim(), path).not.toBe("");
      expect(label.startsWith("$"), path).toBe(false);
      expect(label, path).not.toBe("شاشة");
    }
  });
});
