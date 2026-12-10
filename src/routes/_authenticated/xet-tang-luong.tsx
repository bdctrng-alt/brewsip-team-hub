import { createFileRoute } from "@tanstack/react-router";
import { ComingSoon } from "@/components/ComingSoon";

export const Route = createFileRoute("/_authenticated/xet-tang-luong")({
  head: () => ({
    meta: [
      { title: "Xét tăng lương — Brewsip Staff" },
      { name: "description", content: "Xét tăng lương · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Xét tăng lương — Brewsip Staff" },
      {
        property: "og:description",
        content: "Xét tăng lương · Hệ thống quản lý nhân sự Brewsip Coffee",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => <ComingSoon url="/xet-tang-luong" />,
});
