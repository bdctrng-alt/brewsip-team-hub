import { createFileRoute } from "@tanstack/react-router";
import { ComingSoon } from "@/components/ComingSoon";

export const Route = createFileRoute("/_authenticated/nhan-su")({
  head: () => ({
    meta: [
      { title: "Nhân sự — Brewsip Staff" },
      { name: "description", content: "Nhân sự · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Nhân sự — Brewsip Staff" },
      { property: "og:description", content: "Nhân sự · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => <ComingSoon url="/nhan-su" />,
});
