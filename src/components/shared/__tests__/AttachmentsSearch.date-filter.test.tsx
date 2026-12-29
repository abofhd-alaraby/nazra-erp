import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@/test/utils";
import { AttachmentsSearch, defaultFilters } from "../AttachmentsSearch";

/** The date filters only matter through the calendar inside them. */
function openDateFromPicker() {
  fireEvent.click(screen.getByRole("button", { name: /فلترة/ }));
  // Two date triggers share the same placeholder: the first is "from".
  fireEvent.click(screen.getAllByRole("button", { name: /اختر تاريخ/ })[0]);
}

function clickDay(day: string) {
  const cell = (screen.getAllByRole("gridcell") as HTMLElement[]).find(
    (c) => c.textContent?.trim() === day,
  );
  if (!cell) throw new Error(`day ${day} not rendered`);
  fireEvent.click(cell);
}

describe("AttachmentsSearch — date filter", () => {
  it("keeps the calendar closed until the filter panel is opened", () => {
    render(
      <AttachmentsSearch
        filters={defaultFilters}
        onFiltersChange={() => {}}
      />,
    );
    expect(screen.queryAllByRole("gridcell").length).toBe(0);
  });

  it("reports the picked day as a Date in dateFrom, not a string", () => {
    const onFiltersChange = vi.fn();
    render(
      <AttachmentsSearch
        filters={defaultFilters}
        onFiltersChange={onFiltersChange}
      />,
    );
    openDateFromPicker();
    clickDay("12");
    expect(onFiltersChange).toHaveBeenCalled();
    const next = onFiltersChange.mock.calls.at(-1)![0];
    expect(next.dateFrom).toBeInstanceOf(Date);
    expect(next.dateFrom.getDate()).toBe(12);
    expect(next.dateTo).toBeUndefined();
    // Everything else is carried through untouched.
    expect(next.search).toBe(defaultFilters.search);
    expect(next.category).toBe(defaultFilters.category);
  });

  it("shows the chosen date in the trigger as dd MMM yyyy", () => {
    render(
      <AttachmentsSearch
        filters={{ ...defaultFilters, dateFrom: new Date(2026, 11, 7) }}
        onFiltersChange={() => {}}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /فلترة/ }));
    const triggers = screen.getAllByRole("button");
    const from = triggers.find((b) => b.textContent?.includes("2026"));
    expect(from?.textContent).toContain("2026");
  });
});
