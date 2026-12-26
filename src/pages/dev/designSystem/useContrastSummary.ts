import { useEffect, useState, type RefObject } from "react";

/** WCAG 2.1 relative luminance of an sRGB triple. */
function luminance([r, g, b]: [number, number, number]): number {
  const channel = (value: number) => {
    const v = value / 255;
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
}

/**
 * Any CSS colour to an sRGB quadruple. The browser normalises the string, so
 * hsl(), oklch(), color(srgb …) and color-mix() results all land on the same
 * scale. Parsing the string with a regex dropped every colour the browser
 * reported in a form the pattern did not know, which is how the badges stayed
 * out of the summary while it claimed to cover the page.
 */
let canvas: HTMLCanvasElement | null = null;
let canvasCtx: CanvasRenderingContext2D | null = null;

function parseColour(input: string): [number, number, number, number] | null {
  if (typeof document === "undefined") return null;
  if (!canvas || !canvasCtx) {
    canvas = document.createElement("canvas");
    canvas.width = 1;
    canvas.height = 1;
    canvasCtx = canvas.getContext("2d", { willReadFrequently: true });
  }
  if (!canvasCtx) return null;
  // The browser is the parser: an unparsable colour leaves fillStyle alone, so
  // ask CSS.supports first instead of seeding the context with a sentinel value.
  if (typeof CSS !== "undefined" && !CSS.supports("color", input)) return null;
  canvasCtx.clearRect(0, 0, 1, 1);
  canvasCtx.fillStyle = input;
  canvasCtx.fillRect(0, 0, 1, 1);
  const pixel = canvasCtx.getImageData(0, 0, 1, 1).data;
  return [pixel[0], pixel[1], pixel[2], pixel[3] / 255];
}

/** The surface a text node actually sits on: every painted ancestor, composited. */
function effectiveBackground(element: Element): [number, number, number] {
  const layers: Array<[number, number, number, number]> = [];
  let node: Element | null = element;
  while (node) {
    const colour = parseColour(getComputedStyle(node).backgroundColor);
    if (colour && colour[3] > 0) layers.push(colour);
    node = node.parentElement;
  }
  let base: [number, number, number] = [255, 255, 255];
  for (let i = layers.length - 1; i >= 0; i -= 1) {
    const [r, g, b, a] = layers[i];
    base = [r * a + base[0] * (1 - a), g * a + base[1] * (1 - a), b * a + base[2] * (1 - a)];
  }
  return base;
}

export interface ContrastSummary {
  /** How many text elements sit under the target ratio. */
  under: number;
  /** The lowest ratio found, to two decimals. */
  min: number;
  /** How many text elements were measured. */
  measured: number;
}

/**
 * Measures the live page the way the reader sees it: every element that owns
 * text, its computed colour against the surface it sits on. The editor only
 * reports the result — it never changes a colour on its own.
 */
export function useContrastSummary(
  root: RefObject<HTMLElement | null>,
  target: number,
  deps: unknown[],
): ContrastSummary {
  const [summary, setSummary] = useState<ContrastSummary>({ under: 0, min: 0, measured: 0 });

  useEffect(() => {
    const node = root.current;
    if (!node) return;
    const ratios: number[] = [];
    node.querySelectorAll<HTMLElement>("*").forEach((element) => {
      const ownText = Array.from(element.childNodes)
        .filter((child) => child.nodeType === Node.TEXT_NODE && child.textContent?.trim())
        .map((child) => child.textContent?.trim() ?? "")
        .join(" ")
        .trim();
      if (!ownText) return;
      const style = getComputedStyle(element);
      if (style.display === "none" || style.visibility === "hidden" || Number(style.opacity) === 0) return;
      const colour = parseColour(style.color);
      if (!colour) return;
      const bg = effectiveBackground(element);
      const fg: [number, number, number] = [
        colour[0] * colour[3] + bg[0] * (1 - colour[3]),
        colour[1] * colour[3] + bg[1] * (1 - colour[3]),
        colour[2] * colour[3] + bg[2] * (1 - colour[3]),
      ];
      const l1 = luminance(fg);
      const l2 = luminance(bg);
      ratios.push((Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05));
    });
    if (!ratios.length) {
      setSummary({ under: 0, min: 0, measured: 0 });
      return;
    }
    setSummary({
      under: ratios.filter((ratio) => ratio < target).length,
      min: Math.round(Math.min(...ratios) * 100) / 100,
      measured: ratios.length,
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);

  return summary;
}
