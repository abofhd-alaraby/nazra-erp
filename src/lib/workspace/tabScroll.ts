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
 * visible.
 *
 * It writes `scrollLeft` directly — `scrollTo`/`scrollIntoView` reported no
 * movement at all on the phone — and tries both signs, because a browser may
 * report `scrollLeft` as negative (Chrome in RTL) or positive (LTR).
 */
export function revealChip(
  track: HTMLElement,
  chip: HTMLElement,
  padding = 8,
): boolean {
  if (track.clientWidth === 0) return false;

  for (let attempt = 0; attempt < 3; attempt += 1) {
    const delta = measure(track, chip, padding);
    if (delta === 0) return true;

    const before = track.scrollLeft;
    track.scrollLeft = before + delta;
    if (track.scrollLeft !== before) continue;

    track.scrollLeft = before - delta;
    if (track.scrollLeft !== before) continue;

    return false;
  }

  return measure(track, chip, padding) === 0;
}
