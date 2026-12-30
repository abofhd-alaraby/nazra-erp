import { createFileRoute } from "@tanstack/react-router";

import { CompaniesScreen } from "@/pages/platform/companies/CompaniesScreen";
import { DEMO_COMPANIES } from "@/pages/platform/companies/demoCompanies";

/**
 * مسار ديمو للمراجعة البصرية فقط — بيحمّل نفس مكوّن الشاشة ببيانات تجريبية،
 * من غير تسجيل دخول ومن غير أي قراءة من القاعدة.
 *
 * أي لقطة من المسار ده **مش** دليل على إن الشاشة شغالة على الباك اند الحقيقي.
 * الشاشة الحقيقية: `/platform/companies`.
 */
export const Route = createFileRoute("/companies-demo")({
  ssr: false,
  component: CompaniesDemoRoute,
});

function CompaniesDemoRoute() {
  return <CompaniesScreen rows={DEMO_COMPANIES} demo />;
}
