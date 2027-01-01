import { FIGURES } from "@/lib/reports/inclusion";
import { cn } from "@/lib/utils";

/**
 * The line under a number that says what the number is made of.
 *
 * A figure without its basis reads as a fact about the business, when it is a
 * fact about a set of rows. The sentence comes from the figure's definition in
 * `src/lib/reports/inclusion.ts`, so a screen cannot describe a number
 * differently from the query that produced it.
 */
export function BasisNote({
  figure,
  className,
}: {
  figure: keyof typeof FIGURES;
  className?: string;
}) {
  const definition = FIGURES[figure];
  if (!definition) return null;
  return (
    <p
      data-basis={definition.basis}
      className={cn("text-3xs text-muted-foreground leading-tight", className)}
    >
      الأساس: {definition.basisNote}
    </p>
  );
}

export default BasisNote;
