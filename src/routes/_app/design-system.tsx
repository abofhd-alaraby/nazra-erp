import { createFileRoute } from "@tanstack/react-router";
import { lazy, Suspense } from "react";
import { PageLoader } from "@/components/layout/PageLoader";

// Internal reference page (design-system plan, item 9). It sits under the
// authenticated app layout, so the partner and any new developer can open it
// on production, and it renders the same components the screens use.
const DesignSystemPage = lazy(() => import("@/pages/dev/DesignSystemPage"));

export const Route = createFileRoute("/_app/design-system")({
  component: DesignSystemRoute,
});

function DesignSystemRoute() {
  return (
    <Suspense fallback={<PageLoader />}>
      <DesignSystemPage />
    </Suspense>
  );
}
