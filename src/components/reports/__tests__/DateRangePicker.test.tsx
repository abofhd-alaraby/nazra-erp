import { useState } from "react";
import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@/test/utils";
import { DateRangePicker } from "../DateRangePicker";

function Harness({ onSelect }: { onSelect?: (f?: Date, t?: Date) => void }) {
  const [from, setFrom] = useState<Date | undefined>(undefined);
  const [to, setTo] = useState<Date | undefined>(undefined);
  return (
    <DateRangePicker
      from={from}
      to={to}
      onSelect={(f, t) => {
        setFrom(f);
        setTo(t);
        onSelect?.(f, t);
      }}
    />
  );
}

/** The day buttons of the open calendar, by their visible number. */
function dayCells(): HTMLElement[] {
  return screen.getAllByRole("gridcell") as HTMLElement[];
}

function clickDay(day: string) {
  const cell = dayCells().find((c) => c.textContent?.trim() === day);
  if (!cell) throw new Error(`day ${day} not rendered`);
  fireEvent.click(cell);
}

describe("DateRangePicker", () => {
  it("shows the placeholder while no range is chosen", () => {
    render(<Harness />);
    expect(screen.getByRole("button", { name: /اختر الفترة/ })).toBeTruthy();
  });

  it("renders the chosen range as dd/MM/yyyy", () => {
    render(
      <DateRangePicker
        from={new Date(2026, 11, 1)}
        to={new Date(2026, 11, 15)}
        onSelect={() => {}}
      />,
    );
    expect(screen.getByRole("button").textContent).toContain(
      "01/12/2026 - 15/12/2026",
    );
  });

  it("opens the calendar when the trigger is clicked", () => {
    render(<Harness />);
    expect(screen.queryAllByRole("gridcell").length).toBe(0);
    fireEvent.click(screen.getByRole("button", { name: /اختر الفترة/ }));
    // Two months are rendered.
    expect(dayCells().length).toBeGreaterThan(28);
  });

  it("hands the first click back as the start of the range", () => {
    const onSelect = vi.fn();
    render(<Harness onSelect={onSelect} />);
    fireEvent.click(screen.getByRole("button", { name: /اختر الفترة/ }));
    clickDay("10");
    expect(onSelect).toHaveBeenCalled();
    const [from, to] = onSelect.mock.calls.at(-1)!;
    expect(from).toBeInstanceOf(Date);
    expect((from as Date).getDate()).toBe(10);
    expect(to).toBeUndefined();
  });

  it("closes after the second click and reports both ends", () => {
    const onSelect = vi.fn();
    render(<Harness onSelect={onSelect} />);
    fireEvent.click(screen.getByRole("button", { name: /اختر الفترة/ }));
    clickDay("10");
    clickDay("15");
    const [from, to] = onSelect.mock.calls.at(-1)!;
    expect((from as Date).getDate()).toBe(10);
    expect((to as Date).getDate()).toBe(15);
    expect(screen.getByRole("button").textContent).toContain("10");
  });
});
