import { describe, it, expect } from "vitest";
import { chipScrollDelta, revealChip } from "./tabScroll";

describe("chipScrollDelta", () => {
  const track = { trackLeft: 0, trackRight: 300 };

  it("asks for nothing when the chip is fully inside", () => {
    expect(chipScrollDelta({ ...track, chipLeft: 100, chipRight: 200 })).toBe(
      0,
    );
  });

  it("pulls back when the chip is cut on the left", () => {
    // The exact case from the phone: the active chip sat at left = -45.
    expect(chipScrollDelta({ ...track, chipLeft: -45, chipRight: 30 })).toBe(
      -53,
    );
  });

  it("pushes forward when the chip is cut on the right", () => {
    expect(chipScrollDelta({ ...track, chipLeft: 280, chipRight: 380 })).toBe(
      88,
    );
  });

  it("keeps a padding of 8px at both ends", () => {
    expect(chipScrollDelta({ ...track, chipLeft: 4, chipRight: 40 })).toBe(-4);
    expect(chipScrollDelta({ ...track, chipLeft: 290, chipRight: 296 })).toBe(
      4,
    );
  });

  it("treats a chip that starts inside the padding as cut", () => {
    expect(chipScrollDelta({ ...track, chipLeft: 6, chipRight: 60 })).toBe(-2);
  });

  it("respects a custom padding", () => {
    expect(
      chipScrollDelta({ ...track, chipLeft: 12, chipRight: 60, padding: 16 }),
    ).toBe(-4);
  });
});

/**
 * A stand-in for the real bar. The chip's box follows `scrollLeft`, and the
 * track clamps it the way a browser does: negative in an RTL scroller, positive
 * in an LTR one, limited by `scrollWidth - clientWidth`.
 */
function scene(options: {
  rtl: boolean;
  chipLeft: number;
  chipWidth: number;
  trackWidth?: number;
  scrollWidth?: number;
}) {
  const trackWidth = options.trackWidth ?? 300;
  let scrollWidth = options.scrollWidth ?? 600;
  let scroll = 0;
  const chip = {
    getBoundingClientRect: () => ({
      left: options.chipLeft - scroll,
      right: options.chipLeft + options.chipWidth - scroll,
    }),
  };
  const track = {
    clientWidth: trackWidth,
    get scrollWidth() {
      return scrollWidth;
    },
    get scrollLeft() {
      return scroll;
    },
    set scrollLeft(value: number) {
      const max = Math.max(0, scrollWidth - trackWidth);
      scroll = options.rtl
        ? Math.min(0, Math.max(-max, value))
        : Math.max(0, Math.min(max, value));
    },
    getBoundingClientRect: () => ({ left: 0, right: trackWidth }),
  };
  return {
    track: track as unknown as HTMLElement,
    chip: chip as unknown as HTMLElement,
    get scroll() {
      return scroll;
    },
    /** Simulates the restored tabs arriving and pushing the chip out. */
    restore(left: number, contentWidth: number) {
      options.chipLeft = left;
      scrollWidth = contentWidth;
    },
  };
}

describe("revealChip", () => {
  it("reproduces the phone case: 334px row, 6 tabs, active chip at -45", () => {
    const s = scene({
      rtl: true,
      chipLeft: 260,
      chipWidth: 60,
      trackWidth: 334,
      scrollWidth: 334,
    });
    // One tab: it fits, so nothing moves.
    expect(revealChip(s.track, s.chip)).toBe(true);
    expect(s.scroll).toBe(0);

    // The other five arrive from the session: the row now overflows and the
    // active chip is pushed out on the left, exactly as measured on the phone.
    s.restore(-45, 427);
    expect(revealChip(s.track, s.chip)).toBe(true);
    expect(s.scroll).toBe(-53);
    expect(chipScrollDelta({ ...box(s), padding: 8 })).toBe(0);
  });

  it("scrolls an LTR bar (positive scrollLeft) until the chip is inside", () => {
    const s = scene({
      rtl: false,
      chipLeft: 280,
      chipWidth: 100,
      trackWidth: 334,
      scrollWidth: 427,
    });
    expect(revealChip(s.track, s.chip)).toBe(true);
    expect(s.scroll).toBe(54);
  });

  it("leaves the bar alone when the chip is already visible", () => {
    const s = scene({ rtl: true, chipLeft: 100, chipWidth: 75 });
    expect(revealChip(s.track, s.chip)).toBe(true);
    expect(s.scroll).toBe(0);
  });

  it("gives up on a track that is not on screen", () => {
    const s = scene({
      rtl: true,
      chipLeft: -45,
      chipWidth: 75,
      trackWidth: 0,
    });
    expect(revealChip(s.track, s.chip)).toBe(false);
    expect(s.scroll).toBe(0);
  });
});

/** Current boxes of a scene, for re-measuring after a scroll. */
function box(s: { track: HTMLElement; chip: HTMLElement }) {
  const t = s.track.getBoundingClientRect();
  const c = s.chip.getBoundingClientRect();
  return {
    chipLeft: c.left,
    chipRight: c.right,
    trackLeft: t.left,
    trackRight: t.right,
  };
}
