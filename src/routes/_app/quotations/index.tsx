import { createFileRoute, redirect } from "@tanstack/react-router";

/**
 * The legacy quotations screen is retired: every quote now lives in the
 * unified `quotes` stack (draft -> sent -> accepted -> converted, with the
 * print/PDF preview). Old links land on the unified page instead.
 */
export const Route = createFileRoute("/_app/quotations/")({
  beforeLoad: () => {
    throw redirect({ to: "/quotes" });
  },
});
