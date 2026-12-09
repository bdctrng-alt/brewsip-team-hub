import { createFileRoute } from "@tanstack/react-router";
import { ComingSoon } from "@/components/ComingSoon";

export const Route = createFileRoute("/_authenticated/kpi-thuong")({
  head: () => ({
    meta: [
      { title: "KPI & Thưởng — Brewsip Staff" },
      { name: "description", content: "KPI & Thưởng · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "KPI & Thưởng — Brewsip Staff" },
      { property: "og:description", content: "KPI & Thưởng · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => <ComingSoon url="/kpi-thuong" />,
});
