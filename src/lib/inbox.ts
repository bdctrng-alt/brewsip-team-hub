/** SQL 44: what is waiting for the signed-in person's decision, per store. */
export type InboxKind =
  | "violation"
  | "shift_request"
  | "attendance"
  | "advance"
  | "payroll"
  | "bonus_sheet"
  | "kpi_target"
  | "kpi_split"
  | "raise"
  | "training";
export type InboxItem = {
  kind: InboxKind;
  store_id: string | null;
  store_name: string;
  count: number;
};
export const INBOX: Record<InboxKind, { label: string; href: string }> = {
  violation: { label: "Biên bản vi phạm chờ duyệt", href: "/vi-pham?status=pending" },
  shift_request: { label: "Xin nghỉ / đổi ca chờ duyệt", href: "/lich-lam?tab=xin-nghi" },
  attendance: { label: "Chấm công cần xử lý (31 ngày qua)", href: "/lich-lam?tab=cham-cong" },
  advance: { label: "Ứng lương chờ duyệt", href: "/bang-luong" },
  payroll: { label: "Bảng lương chờ duyệt", href: "/bang-luong" },
  bonus_sheet: { label: "Bảng thưởng tháng chờ duyệt", href: "/kpi-thuong?tab=bang-thuong" },
  kpi_target: { label: "Mục tiêu doanh thu chờ duyệt", href: "/kpi-thuong?tab=muc-tieu" },
  kpi_split: { label: "Chia thưởng doanh thu chờ duyệt", href: "/kpi-thuong?tab=muc-tieu" },
  raise: { label: "Đề xuất tăng lương chờ duyệt", href: "/xet-tang-luong?status=pending" },
  training: { label: "Bài đào tạo chờ duyệt", href: "/dao-tao" },
};
/** Same order as INBOX; unknown kinds (newer database) are dropped. */
export function inboxRows(items: InboxItem[]) {
  const order = Object.keys(INBOX) as InboxKind[];
  return items
    .filter((i) => i.kind in INBOX && i.count > 0)
    .sort(
      (a, b) =>
        order.indexOf(a.kind) - order.indexOf(b.kind) || a.store_name.localeCompare(b.store_name),
    );
}
