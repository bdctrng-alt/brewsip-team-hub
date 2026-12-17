import { createFileRoute, redirect } from "@tanstack/react-router";

// The monthly bonus sheet now lives as a tab of "KPI & Thưởng" (Owner 2026-12-17).
export const Route = createFileRoute("/_authenticated/bang-thuong")({
  beforeLoad: () => {
    throw redirect({ to: "/kpi-thuong", search: { tab: "bang-thuong" } as never });
  },
});
