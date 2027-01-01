import { lazy } from "react";
const SupplierInfoTab = lazy(
  () => import("@/components/suppliers/SupplierInfoTab"),
);
export default SupplierInfoTab;
