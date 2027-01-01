import { describe, expect, it, vi } from "vitest";
import { render, screen, fireEvent } from "@testing-library/react";
import { InvoiceDeleteUndoBar } from "../InvoiceDeleteUndoBar";
import { InvoiceAgingStrip } from "../InvoiceAgingStrip";
import type { AgingBucketResult } from "@/lib/invoices/aging";

describe("InvoiceDeleteUndoBar", () => {
  it("names the invoice and counts the seconds left", () => {
    render(
      <InvoiceDeleteUndoBar
        label="INV-0000-00000"
        secondsLeft={4}
        windowSeconds={5}
        onUndo={() => {}}
      />,
    );
    expect(screen.getByRole("status")).toHaveTextContent("INV-0000-00000");
    expect(screen.getByRole("status")).toHaveTextContent("4");
  });

  it("calls onUndo once when the undo button is pressed", () => {
    const onUndo = vi.fn();
    render(
      <InvoiceDeleteUndoBar
        label="INV-1"
        secondsLeft={5}
        windowSeconds={5}
        onUndo={onUndo}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /تراجع/ }));
    expect(onUndo).toHaveBeenCalledTimes(1);
  });
});

const buckets: AgingBucketResult[] = [
  { key: "not_due", count: 3, remaining: 132600 },
  { key: "d0_30", count: 0, remaining: 0 },
  { key: "d31_60", count: 0, remaining: 0 },
  { key: "d61_90", count: 0, remaining: 0 },
  { key: "d90_plus", count: 1, remaining: 700 },
  { key: "no_due_date", count: 4, remaining: 49196 },
];

describe("InvoiceAgingStrip", () => {
  it("shows every range with its count and remaining balance", () => {
    render(<InvoiceAgingStrip buckets={buckets} canSeeMoney />);
    const strip = screen.getByRole("region", { name: "أعمار الدين" });
    expect(strip).toHaveTextContent("غير مستحقة");
    expect(strip).toHaveTextContent("0–30 يوم");
    expect(strip).toHaveTextContent("31–60 يوم");
    expect(strip).toHaveTextContent("61–90 يوم");
    expect(strip).toHaveTextContent("+90 يوم");
    expect(strip).toHaveTextContent("بدون تاريخ استحقاق");
    expect(strip).toHaveTextContent("132,600");
    expect(strip).toHaveTextContent("49,196");
  });

  it("puts the oldest bucket that carries debt first and marks it", () => {
    render(<InvoiceAgingStrip buckets={buckets} canSeeMoney dense />);
    const chips = screen
      .getByRole("region", { name: "أعمار الدين" })
      .querySelectorAll("li");
    expect(chips[0]).toHaveAttribute("data-oldest", "true");
    expect(chips[0]).toHaveTextContent("+90");
    expect(chips[0].getAttribute("aria-label")).toContain("أقدم شريحة متأخرة");
  });

  it("keeps the counts but hides the balances when money is not allowed", () => {
    render(<InvoiceAgingStrip buckets={buckets} canSeeMoney={false} />);
    const strip = screen.getByRole("region", { name: "أعمار الدين" });
    expect(strip).toHaveTextContent("3");
    expect(strip).not.toHaveTextContent("132,600");
  });

  it("says there is nothing to collect instead of showing an empty strip", () => {
    const empty = buckets.map((bucket) => ({
      ...bucket,
      count: 0,
      remaining: 0,
    }));
    render(<InvoiceAgingStrip buckets={empty} canSeeMoney />);
    expect(
      screen.getByRole("region", { name: "أعمار الدين" }),
    ).toHaveTextContent("مفيش أرصدة متبقية");
  });
});
