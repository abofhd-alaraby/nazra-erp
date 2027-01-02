import { formatDate, formatNumber } from "@/lib/format";
// Arabic font support for PDF generation
// Supports multiple fonts: Cairo, Amiri, Noto Sans Arabic, Tajawal

export type PdfFontKey = "cairo" | "amiri" | "noto-sans-arabic" | "tajawal";

export interface FontConfig {
  key: PdfFontKey;
  name: string;
  displayName: string;
  arabicName: string;
  description: string;
  urls: string[];
  googleFontFamily: string;
}

/**
 * Local-first strategy: each font lists `/fonts/<file>.ttf` from the public/
 * folder FIRST, then falls back to remote CDNs. To self-host a font, drop
 * the TTF into `public/fonts/` matching the filename below — `loadArabicFont`
 * will pick it up automatically with no other code changes.
 */
export const AVAILABLE_FONTS: FontConfig[] = [
  {
    key: "amiri",
    name: "Amiri",
    displayName: "Amiri",
    arabicName: "أميري",
    description: "خط كلاسيكي نسخي - الأفضل لتصدير PDF (يدعم كل الحروف)",
    urls: [
      "/fonts/Amiri-Regular.ttf",
      "https://fonts.gstatic.com/s/amiri/v27/J7aRnpd8CGxBHqUpvrIw74NL.ttf",
      "https://cdn.jsdelivr.net/gh/google/fonts@main/ofl/amiri/Amiri-Regular.ttf",
    ],
    googleFontFamily: "Amiri:wght@400;700",
  },
  {
    key: "cairo",
    name: "Cairo",
    displayName: "Cairo",
    arabicName: "القاهرة",
    description: "خط حديث وواضح - قد لا يعرض بعض الحروف في PDF",
    urls: [
      "/fonts/Cairo-Regular.ttf",
      "https://cdn.jsdelivr.net/gh/Gue3bara/Cairo@7030db78/fonts/ttf/Cairo-Regular.ttf",
    ],
    googleFontFamily: "Cairo:wght@400;500;600;700",
  },
  {
    key: "noto-sans-arabic",
    name: "NotoSansArabic",
    displayName: "Noto Sans Arabic",
    arabicName: "نوتو سانس",
    description: "خط Google الشامل - توافقية قصوى",
    urls: [
      "/fonts/NotoSansArabic-Regular.ttf",
      "https://fonts.gstatic.com/s/notosansarabic/v28/nwpxtLGrOAZMl5nJ_wfgRg3DrWFZWsnVBJ_sS6tlqHHFlhQ5l3sQWIHPqzCfyG2vu3CBFQLaig.ttf",
    ],
    googleFontFamily: "Noto+Sans+Arabic:wght@400;500;600;700",
  },
  {
    key: "tajawal",
    name: "Tajawal",
    displayName: "Tajawal",
    arabicName: "تجوال",
    description: "خط عصري خفيف - مناسب للعروض التقديمية",
    urls: [
      "/fonts/Tajawal-Regular.ttf",
      "https://fonts.gstatic.com/s/tajawal/v9/Iura6YBj_oCad4k1rzaLCr5IlLA.ttf",
      "https://cdn.jsdelivr.net/gh/google/fonts@main/ofl/tajawal/Tajawal-Regular.ttf",
    ],
    googleFontFamily: "Tajawal:wght@400;500;700",
  },
];

/**
 * Safe fallback CSS font stack: prefers the requested font, then any locally
 * installed Arabic-capable system font, then generic sans-serif. Never breaks
 * even when no network and no local TTF.
 */
export const SAFE_ARABIC_FONT_STACK =
  "'Segoe UI','Tahoma','Geeza Pro','Damascus','Al Bayan','Noto Sans Arabic',Arial,sans-serif";

/**
 * Probe a local font URL with HEAD; resolves true only when the file exists
 * with a sensible content-length. Used by the print window to decide whether
 * to inject a local @font-face or fall back to Google Fonts.
 */
export async function isLocalFontAvailable(url: string): Promise<boolean> {
  try {
    const res = await fetch(url, { method: "HEAD", cache: "force-cache" });
    if (!res.ok) return false;
    const len = Number(res.headers.get("content-length") || 0);
    return len === 0 || len > 10000; // some servers omit length; allow that
  } catch {
    return false;
  }
}

// Default font name used in jsPDF
export let ARABIC_FONT_NAME = "Amiri";

export function getFontConfig(key: PdfFontKey): FontConfig {
  return AVAILABLE_FONTS.find((f) => f.key === key) || AVAILABLE_FONTS[0];
}

// Load font from URL and return base64
export async function loadArabicFont(
  fontKey: PdfFontKey = "amiri",
): Promise<string | null> {
  const config = getFontConfig(fontKey);

  if (config.urls.length === 0) {
    console.error(`[Font] Font "${config.name}" has no URLs configured`);
    return null;
  }

  for (const url of config.urls) {
    try {
      if (import.meta.env.DEV)
        console.log(`[Font] Trying to load "${config.name}" from: ${url}`);
      const response = await fetch(url);
      if (!response.ok) {
        console.warn(`[Font] HTTP ${response.status} for: ${url}`);
        continue;
      }

      const arrayBuffer = await response.arrayBuffer();

      // Validate file size (must be > 10KB to be a real font file)
      if (arrayBuffer.byteLength < 10000) {
        console.warn(
          `[Font] File too small (${arrayBuffer.byteLength} bytes), likely not a valid font:`,
          url,
        );
        continue;
      }

      // Validate it starts with TTF/OTF magic bytes
      const header = new Uint8Array(arrayBuffer.slice(0, 4));
      const magic =
        (header[0] << 24) | (header[1] << 16) | (header[2] << 8) | header[3];
      if (magic !== 0x00010000 && magic !== 0x4f54544f) {
        console.warn(
          `[Font] Invalid TTF header (magic: 0x${magic.toString(16)}), skipping:`,
          url,
        );
        continue;
      }

      // Warn if this is a Variable Font (has 'fvar' table) - jsPDF doesn't fully support them
      if (isVariableFont(arrayBuffer)) {
        console.warn(
          `[Font] ⚠️ "${config.name}" from ${url} is a Variable Font. jsPDF may render missing glyphs. Prefer static TTF.`,
        );
      }

      const bytes = new Uint8Array(arrayBuffer);
      let binary = "";
      for (let i = 0; i < bytes.length; i++) {
        binary += String.fromCharCode(bytes[i]);
      }
      const base64 = btoa(binary);

      if (import.meta.env.DEV)
        console.log(
          `[Font] ✅ "${config.name}" loaded successfully (${Math.round(arrayBuffer.byteLength / 1024)}KB)`,
        );
      ARABIC_FONT_NAME = config.name;
      return base64;
    } catch (error) {
      console.warn("[Font] Failed to load from:", url, error);
      continue;
    }
  }

  console.error(
    `[Font] ❌ Failed to load "${config.name}" from all ${config.urls.length} sources`,
  );
  return null;
}

// ===== Arabic Text Reshaping =====
// Arabic letters have 4 contextual forms: Isolated, Initial, Medial, Final
// This map uses Unicode Presentation Forms-B (U+FE70-U+FEFF)

// [isolated, final, initial, medial] - 0 means the form doesn't exist (use isolated)
const ARABIC_FORMS: Record<number, [number, number, number, number]> = {
  0x0621: [0xfe80, 0, 0, 0],
  0x0622: [0xfe81, 0xfe82, 0, 0],
  0x0623: [0xfe83, 0xfe84, 0, 0],
  0x0624: [0xfe85, 0xfe86, 0, 0],
  0x0625: [0xfe87, 0xfe88, 0, 0],
  0x0626: [0xfe89, 0xfe8a, 0xfe8b, 0xfe8c],
  0x0627: [0xfe8d, 0xfe8e, 0, 0],
  0x0628: [0xfe8f, 0xfe90, 0xfe91, 0xfe92],
  0x0629: [0xfe93, 0xfe94, 0, 0],
  0x062a: [0xfe95, 0xfe96, 0xfe97, 0xfe98],
  0x062b: [0xfe99, 0xfe9a, 0xfe9b, 0xfe9c],
  0x062c: [0xfe9d, 0xfe9e, 0xfe9f, 0xfea0],
  0x062d: [0xfea1, 0xfea2, 0xfea3, 0xfea4],
  0x062e: [0xfea5, 0xfea6, 0xfea7, 0xfea8],
  0x062f: [0xfea9, 0xfeaa, 0, 0],
  0x0630: [0xfeab, 0xfeac, 0, 0],
  0x0631: [0xfead, 0xfeae, 0, 0],
  0x0632: [0xfeaf, 0xfeb0, 0, 0],
  0x0633: [0xfeb1, 0xfeb2, 0xfeb3, 0xfeb4],
  0x0634: [0xfeb5, 0xfeb6, 0xfeb7, 0xfeb8],
  0x0635: [0xfeb9, 0xfeba, 0xfebb, 0xfebc],
  0x0636: [0xfebd, 0xfebe, 0xfebf, 0xfec0],
  0x0637: [0xfec1, 0xfec2, 0xfec3, 0xfec4],
  0x0638: [0xfec5, 0xfec6, 0xfec7, 0xfec8],
  0x0639: [0xfec9, 0xfeca, 0xfecb, 0xfecc],
  0x063a: [0xfecd, 0xfece, 0xfecf, 0xfed0],
  0x0641: [0xfed1, 0xfed2, 0xfed3, 0xfed4],
  0x0642: [0xfed5, 0xfed6, 0xfed7, 0xfed8],
  0x0643: [0xfed9, 0xfeda, 0xfedb, 0xfedc],
  0x0644: [0xfedd, 0xfede, 0xfedf, 0xfee0],
  0x0645: [0xfee1, 0xfee2, 0xfee3, 0xfee4],
  0x0646: [0xfee5, 0xfee6, 0xfee7, 0xfee8],
  0x0647: [0xfee9, 0xfeea, 0xfeeb, 0xfeec],
  0x0648: [0xfeed, 0xfeee, 0, 0],
  0x0649: [0xfeef, 0xfef0, 0, 0],
  0x064a: [0xfef1, 0xfef2, 0xfef3, 0xfef4],
  0x0640: [0x0640, 0x0640, 0x0640, 0x0640],
};

const LAM_ALEF_LIGATURES: Record<number, [number, number]> = {
  0x0622: [0xfef5, 0xfef6],
  0x0623: [0xfef7, 0xfef8],
  0x0625: [0xfef9, 0xfefa],
  0x0627: [0xfefb, 0xfefc],
};

const RIGHT_JOIN_ONLY = new Set([
  0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0627, 0x062f, 0x0630, 0x0631,
  0x0632, 0x0648, 0x0649, 0x0629,
]);

/**
 * Check if a font file is a Variable Font by looking for the 'fvar' table.
 */
function isVariableFont(buffer: ArrayBuffer): boolean {
  try {
    const view = new DataView(buffer);
    const numTables = view.getUint16(4);
    for (let i = 0; i < numTables && i < 100; i++) {
      const offset = 12 + i * 16;
      if (offset + 4 > buffer.byteLength) break;
      const tag = String.fromCharCode(
        view.getUint8(offset),
        view.getUint8(offset + 1),
        view.getUint8(offset + 2),
        view.getUint8(offset + 3),
      );
      if (tag === "fvar") return true;
    }
  } catch {
    /* ignore parse errors */
  }
  return false;
}

function isArabicLetter(code: number): boolean {
  return code >= 0x0621 && code <= 0x064a && ARABIC_FORMS[code] !== undefined;
}

function isArabicDiacritic(code: number): boolean {
  return code >= 0x064b && code <= 0x0652;
}

function isRtlChar(code: number): boolean {
  return (
    (code >= 0x0600 && code <= 0x06ff) ||
    (code >= 0xfe70 && code <= 0xfeff) ||
    (code >= 0xfb50 && code <= 0xfdff)
  );
}

function isArabicChar(code: number): boolean {
  return isRtlChar(code);
}

export function reshapeArabicText(text: string): string {
  if (!text) return text;
  if (!/[\u0600-\u06FF]/.test(text)) return text;

  const segments: { text: string; isArabic: boolean }[] = [];
  let currentSegment = "";
  let currentIsArabic = false;

  const chars = Array.from(text);
  for (let i = 0; i < chars.length; i++) {
    const code = chars[i].codePointAt(0) || 0;
    const charIsArabic = isArabicChar(code) || isArabicDiacritic(code);

    if (i === 0) {
      currentIsArabic = charIsArabic;
      currentSegment = chars[i];
    } else if (charIsArabic === currentIsArabic) {
      currentSegment += chars[i];
    } else {
      segments.push({ text: currentSegment, isArabic: currentIsArabic });
      currentSegment = chars[i];
      currentIsArabic = charIsArabic;
    }
  }
  if (currentSegment) {
    segments.push({ text: currentSegment, isArabic: currentIsArabic });
  }

  const result = segments.map((seg) => {
    if (!seg.isArabic) return seg.text;
    return reshapeArabicSegment(seg.text);
  });

  return result.join("");
}

function reshapeArabicSegment(text: string): string {
  const chars: number[] = [];
  const diacritics: Map<number, number[]> = new Map();

  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (isArabicDiacritic(code)) {
      if (chars.length > 0) {
        const lastIdx = chars.length - 1;
        if (!diacritics.has(lastIdx)) diacritics.set(lastIdx, []);
        diacritics.get(lastIdx)!.push(code);
      }
    } else {
      chars.push(code);
    }
  }

  const result: string[] = [];

  for (let i = 0; i < chars.length; i++) {
    const code = chars[i];

    if (!isArabicLetter(code)) {
      result.push(String.fromCharCode(code));
      if (diacritics.has(i)) {
        result.push(...diacritics.get(i)!.map((d) => String.fromCharCode(d)));
      }
      continue;
    }

    if (
      code === 0x0644 &&
      i + 1 < chars.length &&
      LAM_ALEF_LIGATURES[chars[i + 1]]
    ) {
      const alefCode = chars[i + 1];
      const ligature = LAM_ALEF_LIGATURES[alefCode];
      const prevConnects =
        i > 0 &&
        isArabicLetter(chars[i - 1]) &&
        !RIGHT_JOIN_ONLY.has(chars[i - 1]);
      const form = prevConnects ? ligature[1] : ligature[0];
      result.push(String.fromCharCode(form));
      if (diacritics.has(i)) {
        result.push(...diacritics.get(i)!.map((d) => String.fromCharCode(d)));
      }
      if (diacritics.has(i + 1)) {
        result.push(
          ...diacritics.get(i + 1)!.map((d) => String.fromCharCode(d)),
        );
      }
      i++;
      continue;
    }

    const forms = ARABIC_FORMS[code];
    if (!forms) {
      result.push(String.fromCharCode(code));
      if (diacritics.has(i)) {
        result.push(...diacritics.get(i)!.map((d) => String.fromCharCode(d)));
      }
      continue;
    }

    const prevConnects =
      i > 0 &&
      isArabicLetter(chars[i - 1]) &&
      !RIGHT_JOIN_ONLY.has(chars[i - 1]);
    const nextExists = i + 1 < chars.length && isArabicLetter(chars[i + 1]);
    const canConnectNext = forms[2] !== 0;

    let formIndex: number;
    if (prevConnects && nextExists && canConnectNext) {
      formIndex = 3;
    } else if (prevConnects) {
      formIndex = 1;
    } else if (nextExists && canConnectNext) {
      formIndex = 2;
    } else {
      formIndex = 0;
    }

    const selectedForm = forms[formIndex] || forms[0];
    result.push(String.fromCharCode(selectedForm));
    if (diacritics.has(i)) {
      result.push(...diacritics.get(i)!.map((d) => String.fromCharCode(d)));
    }
  }

  return result.join("");
}

/**
 * Strip hidden Bidi control characters that corrupt PDF visual ordering.
 * These chars are invisible but affect the Bidi algorithm causing partial reversals.
 */
export function sanitizeBidiText(text: string): string {
  if (!text) return text;
  // Remove all Unicode Bidi control characters
  return (
    text
      // The class is the set of bidi marks and joiners that Arabic shaping has to be
      // free of: U+200C/U+200D are joiners, so the class is flagged as misleading, but
      // matching them one by one is the whole point of the strip.
      .replace(
        // eslint-disable-next-line no-misleading-character-class -- the joiners are what is being removed
        /[\u200E\u200F\u061C\u200B\u200C\u200D\uFEFF\u202A-\u202E\u2066-\u2069]/g,
        "",
      )
      .replace(/\s{2,}/g, " ")
  ); // collapse multiple spaces
}

// Direction types for Bidi algorithm
const DIR_RTL = 1;
const DIR_LTR = 2;
const DIR_NEUTRAL = 0;

function classifyChar(code: number): number {
  // Arabic script ranges (including presentation forms)
  if (
    (code >= 0x0600 && code <= 0x06ff) ||
    (code >= 0xfe70 && code <= 0xfeff) ||
    (code >= 0xfb50 && code <= 0xfdff)
  ) {
    return DIR_RTL;
  }
  // Latin letters
  if (
    (code >= 0x0041 && code <= 0x005a) || // A-Z
    (code >= 0x0061 && code <= 0x007a)
  ) {
    // a-z
    return DIR_LTR;
  }
  // All digit types are LTR
  if (
    (code >= 0x0030 && code <= 0x0039) || // 0-9
    (code >= 0x0660 && code <= 0x0669) || // Arabic-Indic ٠-٩
    (code >= 0x06f0 && code <= 0x06f9)
  ) {
    // Extended Arabic-Indic
    return DIR_LTR;
  }
  return DIR_NEUTRAL;
}

/**
 * Convert reshaped Arabic text from logical order to visual order for jsPDF.
 *
 * Implements a simplified Unicode Bidi algorithm (UAX #9):
 * 1. Sanitize hidden Bidi control characters
 * 2. Classify each character as RTL, LTR, or Neutral
 * 3. Build directional runs
 * 4. Resolve neutral runs: between two same-direction runs → inherit;
 *    between two different-direction runs → inherit from base (RTL)
 * 5. Special handling: neutrals directly adjacent to LTR on BOTH sides
 *    stay LTR (e.g., spaces/punctuation between two English words)
 * 6. Merge adjacent same-direction runs
 * 7. Reverse order of all runs (base direction RTL)
 * 8. Reverse characters inside RTL runs; keep LTR runs as-is
 */
export function toVisualOrder(text: string): string {
  if (!text) return text;

  // Sanitize first
  text = sanitizeBidiText(text);

  const hasRtl = /[\u0600-\u06FF\uFE70-\uFEFF\uFB50-\uFDFF]/.test(text);
  if (!hasRtl) return text;

  const chars = [...text];
  if (chars.length === 0) return text;

  const dirs = chars.map((ch) => classifyChar(ch.codePointAt(0) || 0));

  // Build runs of consecutive same-direction characters
  interface Run {
    type: number;
    start: number;
    end: number;
  }
  const runs: Run[] = [];
  let runStart = 0;
  for (let i = 1; i <= dirs.length; i++) {
    if (i === dirs.length || dirs[i] !== dirs[runStart]) {
      runs.push({ type: dirs[runStart], start: runStart, end: i });
      runStart = i;
    }
  }

  // Resolve NEUTRAL runs based on context
  for (let i = 0; i < runs.length; i++) {
    if (runs[i].type !== DIR_NEUTRAL) continue;

    // Find nearest strong type before and after
    let prevType = DIR_RTL; // base direction
    for (let j = i - 1; j >= 0; j--) {
      if (runs[j].type !== DIR_NEUTRAL) {
        prevType = runs[j].type;
        break;
      }
    }
    let nextType = DIR_RTL; // base direction
    for (let j = i + 1; j < runs.length; j++) {
      if (runs[j].type !== DIR_NEUTRAL) {
        nextType = runs[j].type;
        break;
      }
    }

    // Both neighbors agree → inherit that direction
    // Neighbors disagree → use base direction (RTL)
    if (prevType === nextType) {
      runs[i].type = prevType;
    } else {
      // Special case: if neutral is between LTR runs with only neutrals in between,
      // check if the neutral content is "connective" (spaces, dots in emails, etc.)
      // For PDF RTL base, default to RTL
      runs[i].type = DIR_RTL;
    }
  }

  // Merge adjacent runs of the same resolved type
  const merged: Run[] = [runs[0]];
  for (let i = 1; i < runs.length; i++) {
    const last = merged[merged.length - 1];
    if (runs[i].type === last.type) {
      last.end = runs[i].end;
    } else {
      merged.push({ ...runs[i] });
    }
  }

  // Reverse the order of runs (RTL base direction)
  merged.reverse();

  // Build result: reverse characters inside RTL runs, keep LTR runs as-is
  const result: string[] = [];
  for (const run of merged) {
    const segment = chars.slice(run.start, run.end);
    if (run.type === DIR_RTL) {
      result.push(segment.reverse().join(""));
    } else {
      result.push(segment.join(""));
    }
  }

  return result.join("");
}

export function toArabicNumerals(num: number | string): string {
  const arabicNumerals = ["٠", "١", "٢", "٣", "٤", "٥", "٦", "٧", "٨", "٩"];
  return String(num).replace(/[0-9]/g, (d) => arabicNumerals[parseInt(d)]);
}

export function formatArabicNumber(num: number): string {
  return formatNumber(num);
}

export function formatArabicDate(date: Date | string): string {
  const d = typeof date === "string" ? new Date(date) : date;
  return formatDate(d, {
    year: "numeric",
    month: "long",
    day: "numeric",
  });
}

export async function loadImageAsBase64(url: string): Promise<string | null> {
  try {
    return new Promise((resolve) => {
      const img = new Image();
      img.crossOrigin = "anonymous";
      img.onload = () => {
        const canvas = document.createElement("canvas");
        canvas.width = img.naturalWidth;
        canvas.height = img.naturalHeight;
        const ctx = canvas.getContext("2d");
        if (!ctx) {
          resolve(null);
          return;
        }
        ctx.drawImage(img, 0, 0);
        resolve(canvas.toDataURL("image/png"));
      };
      img.onerror = () => resolve(null);
      img.src = url;
    });
  } catch {
    return null;
  }
}
