/**
 * Design-system page — the site's identity editor (design-system plan, item 9;
 * owner request 17 Dec: turn the page from a catalogue into an editor).
 *
 * The page renders the editor frame from the approved v13 design: the four
 * tabs, the colours section with its live preview, and the catalogue the page
 * used to show distributed across the tabs so nothing was lost.
 */
import { DesignSystemEditor } from "./designSystem/DesignSystemEditor";

export default function DesignSystemPage() {
  return <DesignSystemEditor />;
}
