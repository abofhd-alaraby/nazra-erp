import { supabase } from "@/integrations/supabase/client";
import { getStorageUrl } from "@/lib/storageUrl";
import { buildInvoiceV23Document } from "./buildDocument";
import { toInvoiceV23Data } from "./model";
import { resolveSettings } from "./settings";
import { downloadInvoiceV23Pdf } from "./output";
import {
  requireMoneyGrant,
  type MoneyAccess,
} from "@/lib/invoices/moneyAccess";

/**
 * One invoice, fetched and rendered through the approved v23 template, handed
 * to the browser as a real PDF file.
 *
 * It is the same document the print dialog previews, so the file a list action
 * downloads and the sheet the dialog shows can never drift apart. The logo is
 * re-signed at action time because storage is private.
 */
export async function downloadInvoiceV23ById(
  invoiceId: string,
  access: MoneyAccess,
): Promise<string> {
  // No grant, no fetch and no file: the gate runs before anything is read.
  const grant = requireMoneyGrant(access);
  const [settingsResult, invoiceResult, itemsResult] = await Promise.all([
    supabase.from("company_settings").select("*").maybeSingle(),
    supabase
      .from("invoices")
      .select(`*, customers (name, phone, email)`)
      .eq("id", invoiceId)
      .single(),
    supabase
      .from("invoice_items")
      .select(`*, products (*)`)
      .eq("invoice_id", invoiceId)
      // The template draws rows in the order it receives them, so the file
      // keeps the invoice's own line order instead of whatever the database
      // returns first.
      .order("created_at", { ascending: true })
      .order("id", { ascending: true }),
  ]);
  if (settingsResult.error) throw settingsResult.error;
  if (invoiceResult.error) throw invoiceResult.error;
  if (itemsResult.error) throw itemsResult.error;

  const settings = settingsResult.data;
  const logoUrl = settings?.logo_url
    ? await getStorageUrl("logos", settings.logo_url)
    : null;
  const document = await buildInvoiceV23Document(
    toInvoiceV23Data(
      invoiceResult.data,
      itemsResult.data ?? [],
      settings,
      logoUrl,
    ),
    resolveSettings(settings),
  );
  await downloadInvoiceV23Pdf(document, grant);
  return `${document.title}.pdf`;
}
