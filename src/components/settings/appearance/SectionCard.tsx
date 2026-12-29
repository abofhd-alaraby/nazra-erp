import type { ReactNode } from "react";

interface SectionCardProps {
  index: number;
  title: string;
  summary?: ReactNode;
  hint?: string;
  children: ReactNode;
}

export function SectionCard({
  index,
  title,
  summary,
  hint,
  children,
}: SectionCardProps) {
  return (
    <section className="rounded-xl border border-border bg-card shadow-sm">
      <header className="flex flex-wrap items-center gap-2 border-b border-border px-3 py-2.5">
        <span className="grid h-6 w-6 place-items-center rounded-md bg-primary/10 text-xs font-bold text-primary">
          {index}
        </span>
        <h3 className="text-sm font-semibold text-foreground">{title}</h3>
        {summary ? (
          <span className="rounded-full border border-border px-2 py-0.5 text-[11px] text-muted-foreground">
            {summary}
          </span>
        ) : null}
        {hint ? (
          <span className="ms-auto text-[11px] text-muted-foreground">
            {hint}
          </span>
        ) : null}
      </header>
      <div className="p-3">{children}</div>
    </section>
  );
}
