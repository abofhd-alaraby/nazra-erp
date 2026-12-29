/** Create an isolated, unscaled print DOM. Never inject document CSS into the ERP. */
export async function mountInvoiceDocument(
  html: string,
): Promise<{ frame: HTMLIFrameElement; doc: Document }> {
  const frame = document.createElement("iframe");
  frame.setAttribute("aria-hidden", "true");
  frame.style.cssText =
    "position:fixed;left:-10000px;top:0;width:794px;height:1123px;border:0;pointer-events:none";
  const loaded = new Promise<void>((resolve, reject) => {
    const timer = window.setTimeout(
      () => reject(new Error("Invoice rendering timed out")),
      30000,
    );
    frame.onload = () => {
      clearTimeout(timer);
      resolve();
    };
  });
  frame.srcdoc = html;
  document.body.appendChild(frame);
  try {
    await loaded;
    const doc = frame.contentDocument;
    if (!doc) throw new Error("Invoice document unavailable");
    await doc.fonts.ready;
    await Promise.all(
      Array.from(doc.images).map(async (img) => {
        if (!img.complete)
          await new Promise<void>((resolve) => {
            img.onload = () => resolve();
            img.onerror = () => resolve();
          });
        if (img.naturalWidth === 0)
          throw new Error("The invoice logo could not be loaded");
      }),
    );
    fitInvoiceText(doc);
    return { frame, doc };
  } catch (error) {
    frame.remove();
    throw error;
  }
}

/** Shrink unusually long one-line identifiers within their existing fixed boxes. */
export function fitInvoiceText(doc: Document): void {
  for (const element of doc.querySelectorAll<HTMLElement>(
    ".cname,.activity,.pill,.ncard .no,.icard .line",
  )) {
    const win = doc.defaultView;
    if (!win) continue;
    let size = parseFloat(win.getComputedStyle(element).fontSize);
    while (element.scrollWidth > element.clientWidth && size > 9) {
      size -= 0.5;
      element.style.fontSize = `${size}px`;
    }
  }
}
