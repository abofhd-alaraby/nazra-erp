import "../../src/styles.css";
import { createRoot } from "react-dom/client";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { TooltipProvider } from "@/components/ui/tooltip";
import InvoicesPage from "@/pages/invoices/InvoicesPage";

const params = new URLSearchParams(window.location.search);
if (params.get("theme") === "dark")
  document.documentElement.classList.add("dark");
if (params.get("theme") === "hc")
  document.documentElement.setAttribute("data-theme", "high-contrast");

const queryClient = new QueryClient({
  defaultOptions: {
    queries: { retry: false, refetchOnWindowFocus: false, staleTime: Infinity },
  },
});

createRoot(document.getElementById("root")!).render(
  <QueryClientProvider client={queryClient}>
    <TooltipProvider>
      <div className="min-h-screen bg-background px-4 py-4">
        <InvoicesPage />
      </div>
    </TooltipProvider>
  </QueryClientProvider>,
);
