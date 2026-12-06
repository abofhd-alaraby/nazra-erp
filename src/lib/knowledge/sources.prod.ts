/**
 * Production stub for src/lib/knowledge/sources.ts.
 *
 * The real module turns docs/ and scripts/audits/output/ into build-time raw
 * chunks, and every chunk is a public asset. In a production build vite.config.ts
 * maps "@/lib/knowledge/sources" here: same API, no globs, nothing shipped.
 */
import type { KnowledgeSourceFile } from '@/domain/knowledge';

export function knowledgeSourcePaths(): string[] {
  return [];
}

export async function loadKnowledgeSources(): Promise<KnowledgeSourceFile[]> {
  return [];
}

export function evidencePaths(): string[] {
  return [];
}
