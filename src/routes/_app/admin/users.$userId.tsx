import { createFileRoute } from "@tanstack/react-router";
import UserPermissionsPage from "@/pages/admin/UserPermissionsPage";

export const Route = createFileRoute("/_app/admin/users/$userId")({
  component: UserPermissionsPage,
});
