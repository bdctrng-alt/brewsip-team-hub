import { createFileRoute } from "@tanstack/react-router";
import { ComingSoon } from "@/components/ComingSoon";

export const Route = createFileRoute("/_authenticated/vi-pham")({
  head: () => ({
    meta: [
      { title: "Vi phạm — Brewsip Staff" },
      { name: "description", content: "Vi phạm · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Vi phạm — Brewsip Staff" },
      { property: "og:description", content: "Vi phạm · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => <ComingSoon url="/vi-pham" />,
});
