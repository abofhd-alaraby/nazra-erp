import { createFileRoute, redirect } from "@tanstack/react-router";

// /returns was never a route: the returns screen lives at /credit-notes. Old bookmarks and
// links pointed at /returns and got a 404, so this route sends them to the real page.
export const Route = createFileRoute("/_app/returns")({
  beforeLoad: () => {
    throw redirect({ to: "/credit-notes", replace: true });
  },
});
