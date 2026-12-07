import { createFileRoute } from "@tanstack/react-router";
import InvoiceV5Page from "@/pages/invoices/InvoiceV5Page";

export const Route = createFileRoute("/_app/invoices/new")({
  component: InvoiceV5Page,
});
