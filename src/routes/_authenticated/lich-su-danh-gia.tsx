import { createFileRoute } from "@tanstack/react-router";
import { ComingSoon } from "@/components/ComingSoon";

export const Route = createFileRoute("/_authenticated/lich-su-danh-gia")({
  head: () => ({
    meta: [
      { title: "Lịch sử đánh giá — Brewsip Staff" },
      { name: "description", content: "Lịch sử đánh giá · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:title", content: "Lịch sử đánh giá — Brewsip Staff" },
      { property: "og:description", content: "Lịch sử đánh giá · Hệ thống quản lý nhân sự Brewsip Coffee" },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: () => <ComingSoon url="/lich-su-danh-gia" />,
});
