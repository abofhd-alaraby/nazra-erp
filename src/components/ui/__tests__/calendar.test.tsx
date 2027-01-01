import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@/test/utils";
import { Calendar } from "../calendar";

function clickDay(day: string) {
  const cell = (screen.getAllByRole("gridcell") as HTMLElement[]).find(
    (c) => c.textContent?.trim() === day,
  );
  if (!cell) throw new Error(`day ${day} not rendered`);
  fireEvent.click(cell);
}

describe("Calendar (react-day-picker)", () => {
  it("marks the initial value as selected", () => {
    render(
      <Calendar
        mode="single"
        selected={new Date(2026, 11, 9)}
        defaultMonth={new Date(2026, 11, 1)}
      />,
    );
    const cell = (screen.getAllByRole("gridcell") as HTMLElement[]).find(
      (c) => c.textContent?.trim() === "9",
    )!;
    expect(cell.getAttribute("aria-selected")).toBe("true");
  });

  it("reports the clicked day as a real Date in the shown month", () => {
    const onSelect = vi.fn();
    render(
      <Calendar
        mode="single"
        defaultMonth={new Date(2026, 11, 1)}
        onSelect={onSelect}
      />,
    );
    clickDay("14");
    expect(onSelect).toHaveBeenCalledTimes(1);
    const picked = onSelect.mock.calls[0][0] as Date;
    expect(picked).toBeInstanceOf(Date);
    expect(picked.getFullYear()).toBe(2026);
    expect(picked.getMonth()).toBe(11);
    expect(picked.getDate()).toBe(14);
  });

  it("does not report a day the disabled predicate rejects", () => {
    const onSelect = vi.fn();
    render(
      <Calendar
        mode="single"
        defaultMonth={new Date(2026, 11, 1)}
        onSelect={onSelect}
        disabled={(date: Date) => date < new Date(2026, 11, 10)}
      />,
    );
    clickDay("5");
    expect(onSelect).not.toHaveBeenCalled();
    clickDay("20");
    expect(onSelect).toHaveBeenCalledTimes(1);
    expect((onSelect.mock.calls[0][0] as Date).getDate()).toBe(20);
  });
});
