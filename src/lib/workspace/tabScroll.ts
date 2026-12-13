/**
 * Keeping the active tab in view (unified tabs plan, phase 4 fix).
 *
 * `scrollIntoView` was not enough: in an RTL horizontal scroller it left
 * `scrollLeft` untouched, so the active chip stayed outside the bar. The rule
 * here is measured in screen coordinates instead of scroll coordinates, so the
 * direction of the scroll container never has to be reasoned about: we compute
 * how far the chip is outside the track, try that move, and keep whichever sign
 * actually brings the chip inside.
 */

export interface ChipBox {
  chipLeft: number;
  chipRight: number;
  trackLeft: number;
  trackRight: number;
  /** Breathing room kept at both ends of the track. */
  padding?: number;
}

/**
 * Distance to scroll, in pixels, with the sign of a screen-space shift:
 * negative when the chip is cut on the left, positive when it is cut on the
 * right, and zero when the chip already sits fully inside.
 */
export function chipScrollDelta({
  chipLeft,
  chipRight,
  trackLeft,
  trackRight,
  padding = 8,
}: ChipBox): number {
  if (chipLeft < trackLeft + padding) {
    return -(trackLeft + padding - chipLeft);
  }
  if (chipRight > trackRight - padding) {
    return chipRight - (trackRight - padding);
  }
  return 0;
}

function measure(
  track: HTMLElement,
  chip: HTMLElement,
  padding: number,
): number {
  const t = track.getBoundingClientRect();
  const c = chip.getBoundingClientRect();
  return chipScrollDelta({
    chipLeft: c.left,
    chipRight: c.right,
    trackLeft: t.left,
    trackRight: t.right,
    padding,
  });
}

/**
 * Bring the chip fully inside the track. Returns true when the chip ended up
 * visible. Tries the natural direction first and the opposite one second, so it
 * works whether the browser reports `scrollLeft` as negative (Chrome in RTL) or
 * positive (LTR and some engines).
 */
export function revealChip(
  track: HTMLElement,
  chip: HTMLElement,
  padding = 8,
): boolean {
  if (track.clientWidth === 0) return false;
  const delta = measure(track, chip, padding);
  if (delta === 0) return true;

  const start = track.scrollLeft;
  for (const sign of [1, -1]) {
    track.scrollTo({ left: start + sign * delta, behavior: "auto" });
    if (measure(track, chip, padding) === 0) return true;
  }
  track.scrollTo({ left: start, behavior: "auto" });
  return false;
}
