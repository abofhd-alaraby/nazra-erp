import { useEffect, useRef, useState } from "react";
import {
  fullInvoiceHtml,
  type InvoiceV23Document,
} from "@/lib/pdf/invoiceV23/buildDocument";
import { LAYOUT } from "@/lib/pdf/invoiceV23/paginate";

export function InvoiceV23Preview({
  document,
}: {
  document: InvoiceV23Document;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [scale, setScale] = useState(1);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const observer = new ResizeObserver(([entry]) => {
      if (entry) setScale(Math.min(1, entry.contentRect.width / LAYOUT.pageW));
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  const height =
    document.pageCount * LAYOUT.pageH + (document.pageCount - 1) * 16;
  return (
    <div
      ref={ref}
      className="w-full min-w-0 overflow-hidden"
      data-invoice-preview
    >
      <div
        className="relative mx-auto"
        style={{ width: LAYOUT.pageW * scale, height: height * scale }}
      >
        <iframe
          title="معاينة فاتورة A4"
          sandbox="allow-same-origin"
          className="absolute top-0 end-0 border-0"
          style={{
            width: LAYOUT.pageW,
            height,
            transform: `scale(${scale})`,
            transformOrigin: "top left",
          }}
          srcDoc={fullInvoiceHtml(document.html, document.css, document.title)}
        />
      </div>
    </div>
  );
}
