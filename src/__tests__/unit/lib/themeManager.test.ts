import { describe, it, expect, vi, beforeEach } from "vitest";
import {
  hexToHsl,
  applyTheme,
  saveThemeToLocalStorage,
  getThemeFromLocalStorage,
  defaultThemeConfig,
  ThemeConfig,
} from "@/lib/themeManager";
import { resetBrandTokens } from "@/lib/brandTokens";

describe("hexToHsl", () => {
  it("should convert red (#ff0000) to HSL correctly", () => {
    const result = hexToHsl("#ff0000");
    expect(result.h).toBe(0);
    expect(result.s).toBe(100);
    expect(result.l).toBe(50);
  });

  it("should convert green (#00ff00) to HSL correctly", () => {
    const result = hexToHsl("#00ff00");
    expect(result.h).toBe(120);
    expect(result.s).toBe(100);
    expect(result.l).toBe(50);
  });

  it("should convert blue (#0000ff) to HSL correctly", () => {
    const result = hexToHsl("#0000ff");
    expect(result.h).toBe(240);
    expect(result.s).toBe(100);
    expect(result.l).toBe(50);
  });

  it("should convert white (#ffffff) to HSL correctly", () => {
    const result = hexToHsl("#ffffff");
    expect(result.h).toBe(0);
    expect(result.s).toBe(0);
    expect(result.l).toBe(100);
  });

  it("should convert black (#000000) to HSL correctly", () => {
    const result = hexToHsl("#000000");
    expect(result.h).toBe(0);
    expect(result.s).toBe(0);
    expect(result.l).toBe(0);
  });

  it("should handle hex without # prefix", () => {
    const result = hexToHsl("ff0000");
    expect(result.h).toBe(0);
    expect(result.s).toBe(100);
    expect(result.l).toBe(50);
  });

  it("should return default HSL for invalid hex", () => {
    const result = hexToHsl("invalid");
    expect(result).toEqual({ h: 222, s: 47, l: 51 });
  });

  it("should convert Tailwind blue-600 (#2563eb) correctly", () => {
    const result = hexToHsl("#2563eb");
    // HSL conversion can vary slightly based on algorithm precision
    // The actual calculated value is ~221, allow tolerance
    expect(result.h).toBeGreaterThanOrEqual(217);
    expect(result.h).toBeLessThanOrEqual(225);
    expect(result.s).toBeGreaterThan(80);
    expect(result.l).toBeGreaterThan(40);
    expect(result.l).toBeLessThan(60);
  });
});

describe("applyTheme", () => {
  beforeEach(() => {
    // Reset document for each test
    document.documentElement.className = "";
    document.documentElement.style.cssText = "";
    document.body.style.cssText = "";
    document.getElementById("user-brand-tokens")?.remove();
    resetBrandTokens();
  });

  it("should apply dark theme", () => {
    applyTheme({ theme: "dark" });
    expect(document.documentElement.classList.contains("dark")).toBe(true);
  });

  it("should apply light theme", () => {
    document.documentElement.classList.add("dark");
    applyTheme({ theme: "light" });
    expect(document.documentElement.classList.contains("dark")).toBe(false);
  });

  it("should apply system theme based on media query", () => {
    applyTheme({ theme: "system" });
    // Since matchMedia is mocked to return false, should not have dark
    expect(document.documentElement.classList.contains("dark")).toBe(false);
  });

  it("should apply a chosen primary colour as a token override, never inline", () => {
    applyTheme({ primaryColor: "#ff0000" });
    // The root element keeps no inline custom property: an inline one would beat
    // the stylesheet and freeze the colour across every theme.
    expect(document.documentElement.style.getPropertyValue("--primary")).toBe(
      "",
    );
    const override = document.getElementById("user-brand-tokens");
    expect(override).not.toBeNull();
    expect(override?.textContent).toContain("--primary: 0 100% 50%;");
    // One rule per theme layer, so dark / high-contrast still move the colour.
    expect(override?.textContent).toContain(":root.dark");
    expect(override?.textContent).toContain('[data-theme="high-contrast"]');
  });

  it("should clear the override when the colour is not an explicit choice", () => {
    applyTheme({ primaryColor: "#ff0000" });
    expect(document.getElementById("user-brand-tokens")).not.toBeNull();
    applyTheme({ primaryColor: "" });
    expect(document.getElementById("user-brand-tokens")).toBeNull();
  });

  it("should ignore the colour the old boot writer used as a default", () => {
    applyTheme({ primaryColor: "#2563eb" });
    expect(document.getElementById("user-brand-tokens")).toBeNull();
  });

  it("should never write --accent: it is a surface token, not a brand colour", () => {
    applyTheme({ accentColor: "#16a34a" });
    const css = document.getElementById("user-brand-tokens")?.textContent ?? "";
    // 76 `bg-accent` classes read --accent as a surface. The chosen accent is
    // carried as --brand-accent, which no class consumes yet.
    expect(css).toContain("--brand-accent:");
    expect(css).not.toContain("--accent:");
    expect(css).not.toContain("--accent-text");
    expect(css).not.toContain("--accent-soft");
  });

  it("should keep the accent when a later call only changes the primary", () => {
    applyTheme({ accentColor: "#16a34a" });
    applyTheme({ primaryColor: "#ff0000" });
    const css = document.getElementById("user-brand-tokens")?.textContent ?? "";
    expect(css).toContain("--primary: 0 100% 50%;");
    expect(css).toContain("--brand-accent:");
  });

  it("should leave the token override alone on a theme-only change", () => {
    applyTheme({ primaryColor: "#16a34a" });
    const before = document.getElementById("user-brand-tokens")?.textContent;
    applyTheme({ theme: "dark" });
    expect(document.getElementById("user-brand-tokens")?.textContent).toBe(
      before,
    );
  });

  it("should apply font family", () => {
    applyTheme({ fontFamily: "Cairo" });
    expect(document.body.style.fontFamily).toContain("Cairo");
  });

  it("should apply small font size", () => {
    applyTheme({ fontSize: "small" });
    expect(document.body.style.fontSize).toBe("14px");
  });

  it("should apply medium font size", () => {
    applyTheme({ fontSize: "medium" });
    expect(document.body.style.fontSize).toBe("16px");
  });

  it("should apply large font size", () => {
    applyTheme({ fontSize: "large" });
    expect(document.body.style.fontSize).toBe("18px");
  });

  it("should apply sidebar compact mode", () => {
    applyTheme({ sidebarCompact: true });
    expect(document.documentElement.getAttribute("data-sidebar-compact")).toBe(
      "true",
    );
  });
});

describe("saveThemeToLocalStorage", () => {
  beforeEach(() => {
    vi.mocked(localStorage.getItem).mockReturnValue(null);
    vi.mocked(localStorage.setItem).mockClear();
  });

  it("should save theme to localStorage", () => {
    saveThemeToLocalStorage({ theme: "dark" });
    expect(localStorage.setItem).toHaveBeenCalledWith(
      "user-theme-config",
      expect.stringContaining('"theme":"dark"'),
    );
  });

  it("should merge with existing config", () => {
    vi.mocked(localStorage.getItem).mockReturnValue(
      JSON.stringify({ theme: "light", primaryColor: "#ff0000" }),
    );

    saveThemeToLocalStorage({ fontSize: "large" });

    const savedValue = vi.mocked(localStorage.setItem).mock.calls[0][1];
    const parsed = JSON.parse(savedValue);
    expect(parsed.theme).toBe("light");
    expect(parsed.primaryColor).toBe("#ff0000");
    expect(parsed.fontSize).toBe("large");
  });
});

describe("getThemeFromLocalStorage", () => {
  beforeEach(() => {
    vi.mocked(localStorage.getItem).mockClear();
  });

  it("should return default config when localStorage is empty", () => {
    vi.mocked(localStorage.getItem).mockReturnValue(null);

    const result = getThemeFromLocalStorage();
    expect(result).toEqual(defaultThemeConfig);
  });

  it("should return stored config", () => {
    const storedConfig: ThemeConfig = {
      ...defaultThemeConfig,
      theme: "dark",
      primaryColor: "#ff0000",
    };
    vi.mocked(localStorage.getItem).mockReturnValue(
      JSON.stringify(storedConfig),
    );

    const result = getThemeFromLocalStorage();
    expect(result.theme).toBe("dark");
    expect(result.primaryColor).toBe("#ff0000");
  });

  it("should merge stored config with defaults", () => {
    vi.mocked(localStorage.getItem).mockReturnValue(
      JSON.stringify({ theme: "dark" }),
    );

    const result = getThemeFromLocalStorage();
    expect(result.theme).toBe("dark");
    expect(result.fontFamily).toBe(defaultThemeConfig.fontFamily);
  });

  it("should return default config on JSON parse error", () => {
    vi.mocked(localStorage.getItem).mockReturnValue("invalid json");

    const result = getThemeFromLocalStorage();
    expect(result).toEqual(defaultThemeConfig);
  });
});

describe("defaultThemeConfig", () => {
  it("should have correct default values", () => {
    expect(defaultThemeConfig.theme).toBe("system");
    // Empty on purpose: the tokens in styles.css own the colours until the user
    // picks one (a non-empty value is applied as a token override).
    expect(defaultThemeConfig.primaryColor).toBe("");
    expect(defaultThemeConfig.accentColor).toBe("");
    expect(defaultThemeConfig.fontFamily).toBe("Cairo");
    expect(defaultThemeConfig.fontSize).toBe("medium");
    expect(defaultThemeConfig.sidebarCompact).toBe(false);
  });
});
