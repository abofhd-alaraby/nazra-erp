import { Minus, Plus } from "@/ui/icons";
import { cn } from "@/lib/utils";

interface StepperProps {
  label: string;
  value: number;
  unit?: string;
  min: number;
  max: number;
  step?: number;
  onChange: (value: number) => void;
}

export function Stepper({
  label,
  value,
  unit,
  min,
  max,
  step = 1,
  onChange,
}: StepperProps) {
  const clamp = (next: number) => onChange(Math.min(max, Math.max(min, next)));
  return (
    <div className="flex items-center justify-between gap-2 rounded-md border border-border px-2 py-1">
      <span className="text-xs text-foreground">{label}</span>
      <span className="flex items-center gap-1">
        <button
          type="button"
          aria-label={`أقل ${label}`}
          onClick={() => clamp(value - step)}
          className="grid h-6 w-6 place-items-center rounded border border-border text-muted-foreground hover:bg-muted"
        >
          <Minus className="h-3 w-3" />
        </button>
        <span className="min-w-12 text-center text-xs font-semibold tabular-nums text-foreground">
          {value}
          {unit ? (
            <span className="ms-0.5 font-normal text-muted-foreground">
              {unit}
            </span>
          ) : null}
        </span>
        <button
          type="button"
          aria-label={`أكثر ${label}`}
          onClick={() => clamp(value + step)}
          className="grid h-6 w-6 place-items-center rounded border border-border text-muted-foreground hover:bg-muted"
        >
          <Plus className="h-3 w-3" />
        </button>
      </span>
    </div>
  );
}

interface SliderRowProps {
  label: string;
  value: number;
  min: number;
  max: number;
  step?: number;
  unit?: string;
  onChange: (value: number) => void;
}

export function SliderRow({
  label,
  value,
  min,
  max,
  step = 1,
  unit,
  onChange,
}: SliderRowProps) {
  return (
    <div className="flex flex-wrap items-center gap-2 rounded-md border border-border px-2 py-1">
      <span className="text-xs text-foreground">{label}</span>
      <input
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        onChange={(event) => onChange(Number(event.target.value))}
        className="ms-auto min-w-28 flex-1 accent-primary"
      />
      <span className="w-12 text-end text-xs font-semibold tabular-nums text-foreground">
        {value}
        {unit ? (
          <span className="ms-0.5 font-normal text-muted-foreground">
            {unit}
          </span>
        ) : null}
      </span>
    </div>
  );
}

interface SegmentedProps<T extends string | number> {
  options: { value: T; label: string }[];
  value: T;
  onChange: (value: T) => void;
  size?: "sm" | "md";
}

export function Segmented<T extends string | number>({
  options,
  value,
  onChange,
  size = "sm",
}: SegmentedProps<T>) {
  return (
    <div className="flex flex-wrap overflow-hidden rounded-md border border-border">
      {options.map((option) => {
        const active = option.value === value;
        return (
          <button
            key={String(option.value)}
            type="button"
            aria-pressed={active}
            onClick={() => onChange(option.value)}
            className={cn(
              "transition",
              size === "sm" ? "px-2.5 py-1 text-[11px]" : "px-3 py-1.5 text-xs",
              active
                ? "bg-primary text-primary-foreground"
                : "bg-card text-muted-foreground hover:bg-muted",
            )}
          >
            {option.label}
          </button>
        );
      })}
    </div>
  );
}

/** A colour code always reads left-to-right, even inside an RTL line. */
export function Hex({ value }: { value: string }) {
  return (
    <bdi
      dir="ltr"
      className="inline-block font-mono text-[inherit] tabular-nums"
    >
      {value}
    </bdi>
  );
}
