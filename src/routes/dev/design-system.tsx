import { createFileRoute } from "@tanstack/react-router";
import { lazy, Suspense } from "react";
import NotFound from "@/pages/NotFound";
import { PageLoader } from "@/components/layout/PageLoader";

// DEV-only surface, same guard as the other /dev routes: the page and the
// galleries it renders never enter the production bundle.
const DesignSystemPage = lazy(() => import("@/pages/dev/DesignSystemPage"));

export const Route = createFileRoute("/dev/design-system")({
  component: DevOnlyPage,
});

function DevOnlyPage() {
  if (!import.meta.env.DEV) return <NotFound />;
  return (
    <Suspense fallback={<PageLoader />}>
      <DesignSystemPage />
    </Suspense>
  );
}
