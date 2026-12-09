import { createFileRoute } from "@tanstack/react-router";
import { ComingSoon } from "@/components/ComingSoon";

export const Route = createFileRoute("/_authenticated/checklist-ca")({
  head: () => ({
    meta: [
      { title: "Checklist ca — Brewsip Staff" },
      { name: "description", content: "Checklist ca · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Checklist ca — Brewsip Staff" },
      { property: "og:description", content: "Checklist ca · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => <ComingSoon url="/checklist-ca" />,
});
