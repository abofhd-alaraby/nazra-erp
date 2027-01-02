#!/usr/bin/env node
/**
 * Gate: the generated MCP artifacts must carry the real Supabase project ref.
 *
 * `@lovable.dev/mcp-js` writes two artifacts that carry the OAuth issuer:
 *   - `supabase/functions/mcp/index.ts`  (the edge function bundle, regenerated on every build)
 *   - `.lovable/mcp/manifest.json`       (the snapshot the platform reads)
 *
 * The issuer host is the project ref, and the plugin resolves it from
 * `VITE_SUPABASE_PROJECT_ID` first, then from the top-level `project_id` in
 * `supabase/config.toml`. That config value is deliberately neutral
 * (`nazra-local`), so a build without the variable silently bakes a ref that
 * no Supabase project answers to. The bundle still loads, every token is
 * rejected, and nothing in the build says a word.
 *
 * A wrong value buried silently is worse than a failed build, so this gate
 * runs after every build (`npm run postbuild`) and fails loudly instead.
 *
 * Exit codes:
 *   0  both artifacts carry a real project ref
 *   1  a placeholder (or a runtime lookup that resolves to one) was generated
 *   2  an artifact is missing — the build did not produce what this gate reads
 */
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

const ROOT = process.cwd();
const BUNDLE = resolve(ROOT, "supabase/functions/mcp/index.ts");
const MANIFEST = resolve(ROOT, ".lovable/mcp/manifest.json");

// Values that mean "nobody set the project ref": the neutral id from
// supabase/config.toml, the old plugin's unresolved placeholder, and the
// placeholder used while testing the manifest extraction.
const PLACEHOLDERS = new Set([
  "nazra-local",
  "project-ref-unset",
  "testprojectref",
  "project-ref",
  "",
]);

const problems = [];

function report(artifact, detail) {
  problems.push(`${artifact}: ${detail}`);
}

function readOrMissing(path, label) {
  if (!existsSync(path)) {
    report(label, "الملف مش موجود — البناء ما ولّدوش");
    return null;
  }
  return readFileSync(path, "utf8");
}

const bundle = readOrMissing(BUNDLE, "supabase/functions/mcp/index.ts");
if (bundle !== null) {
  const literal = bundle.match(/projectRef\s*=\s*"([^"]*)"/);
  if (literal) {
    const ref = literal[1];
    if (PLACEHOLDERS.has(ref)) {
      report(
        "supabase/functions/mcp/index.ts",
        `مُصدِّر الـOAuth متولّد بـ"${ref}" — ده مش ref مشروع حقيقي`,
      );
    } else if (!/^[a-z0-9]{20}$/.test(ref)) {
      report(
        "supabase/functions/mcp/index.ts",
        `مُصدِّر الـOAuth متولّد بـ"${ref}" — مش على شكل ref مشروع Supabase`,
      );
    }
  } else if (
    bundle.includes("define_import_meta_env_default.VITE_SUPABASE_PROJECT_ID")
  ) {
    report(
      "supabase/functions/mcp/index.ts",
      "مُصدِّر الـOAuth بيتقرأ وقت التشغيل من define_import_meta_env، واللي بيوصل لـproject-ref-unset",
    );
  } else {
    report(
      "supabase/functions/mcp/index.ts",
      "مش لاقي projectRef في الملف المتولّد — الشكل اتغيّر، راجع الجارد",
    );
  }
}

const manifestText = readOrMissing(MANIFEST, ".lovable/mcp/manifest.json");
if (manifestText !== null) {
  try {
    const issuer = JSON.parse(manifestText)?.auth?.issuer;
    if (typeof issuer !== "string") {
      report(".lovable/mcp/manifest.json", "مفيش auth.issuer في المانيفست");
    } else {
      const ref = issuer.match(
        /^https:\/\/([^.]+)\.supabase\.co\/auth\/v1$/,
      )?.[1];
      if (!ref) {
        report(
          ".lovable/mcp/manifest.json",
          `issuer مش على شكل https://<ref>.supabase.co/auth/v1: ${issuer}`,
        );
      } else if (PLACEHOLDERS.has(ref)) {
        report(
          ".lovable/mcp/manifest.json",
          `issuer فيه "${ref}" — ده مش ref مشروع حقيقي`,
        );
      }
    }
  } catch (error) {
    report(".lovable/mcp/manifest.json", `مش JSON صالح: ${error.message}`);
  }
}

if (problems.length > 0) {
  console.error(
    "✖ mcp-generated: الملفات المتولّدة شايلة ref مشروع غلط أو مش موجود.",
  );
  for (const problem of problems) console.error(`  - ${problem}`);
  console.error("");
  console.error(
    "  التوليد لازم يتم بمتغيّر VITE_SUPABASE_PROJECT_ID مضبوط على ref الإنتاج،",
  );
  console.error(
    "  وإلا الملف بيطلع بـnazra-local بهدوء (من supabase/config.toml).",
  );
  console.error(
    "  Generating without that variable bakes the neutral config id as the issuer.",
  );
  process.exit(
    problems.some((problem) => problem.includes("مش موجود")) ? 2 : 1,
  );
}

console.log("✔ mcp-generated: الملفات المتولّدة شايلة ref المشروع الصح.");
