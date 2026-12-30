/** SQL 44: what is waiting for the signed-in person's decision, per store. */
export type InboxKind =
  | "no_count"
  | "cup_diff"
  | "violation"
  | "shift_request"
  | "attendance"
  | "make_up"
  | "advance"
  | "payroll"
  | "bonus_sheet"
  | "kpi_target"
  | "shift_revenue"
  | "kpi_split"
  | "raise"
  | "training"
  | "checklist_review"
  | "checklist_stuck"
  | "initiative";
export type InboxItem = {
  kind: InboxKind;
  store_id: string | null;
  store_name: string;
  count: number;
  /** Who and when: SQL 60, make_up, "Khải 20/12"; SQL 82, no_count, "Tối nay: Khải ra ca 22:34". */
  note?: string | null;
  /** SQL 107, no_count and cup_diff: the days, for "Đã biết". */
  days?: string[];
};
export const INBOX: Record<InboxKind, { label: string; href: string }> = {
  // SQL 82: the last one out chose "Vẫn ra ca". First, because it can still be counted tonight.
  no_count: { label: "Chưa kiểm hàng cuối ngày", href: "/kho?tab=hom-nay" },
  // SQL 99: loose cups on the bar shelf. Note = "Cốc nhựa M thiếu 7 (tối: …, sáng: …)".
  cup_diff: { label: "Cốc ca sáng đếm lệch với ca tối", href: "/kho?tab=hom-nay&mo=cups" },
  violation: { label: "Biên bản vi phạm chờ duyệt", href: "/vi-pham?status=pending" },
  shift_request: { label: "Xin nghỉ / đổi ca chờ duyệt", href: "/lich-lam?tab=xin-nghi" },
  attendance: { label: "Chấm công cần xử lý", href: "/lich-lam?tab=cham-cong" },
  // SQL 60: meals already paid for off-schedule hours, but no shift on the schedule yet.
  make_up: { label: "Cần xếp lịch bù", href: "/lich-lam?tab=cham-cong" },
  advance: { label: "Ứng lương chờ duyệt", href: "/bang-luong" },
  payroll: { label: "Bảng lương chờ duyệt", href: "/bang-luong" },
  bonus_sheet: { label: "Bảng thưởng tháng chờ duyệt", href: "/kpi-thuong?tab=bang-thuong" },
  kpi_target: { label: "Mục tiêu doanh thu chờ duyệt", href: "/kpi-thuong?tab=muc-tieu" },
  // SQL 96b: a Trưởng ca typed it, Quản lý trở lên approve. Note = "Ca chiều 27/12, …".
  shift_revenue: { label: "Doanh thu ca chờ duyệt", href: "/kpi-thuong?tab=doanh-thu-ca" },
  kpi_split: { label: "Chia thưởng doanh thu chờ duyệt", href: "/kpi-thuong?tab=muc-tieu" },
  raise: { label: "Đề xuất tăng lương chờ duyệt", href: "/xet-tang-luong?status=pending" },
  // SQL 61
  checklist_review: {
    label: "Việc checklist chờ kết luận trách nhiệm",
    href: "/checklist-ca?tab=ton-dong",
  },
  checklist_stuck: { label: "Việc checklist tồn quá 1 ngày", href: "/checklist-ca?tab=ton-dong" },
  initiative: {
    label: "Việc nhân viên làm giúp ca khác, chờ xét điểm chủ động",
    href: "/checklist-ca?tab=chu-dong",
  },
  training: { label: "Bài đào tạo chờ duyệt", href: "/dao-tao?status=review" },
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

/** Kinds decided on a page that shows one month: the month has to be found first. */
export const MONTHLY = ["advance", "payroll", "bonus_sheet", "kpi_target", "kpi_split"] as const;
export type MonthlyKind = (typeof MONTHLY)[number];
export const isMonthly = (k: InboxKind): k is MonthlyKind =>
  (MONTHLY as readonly string[]).includes(k);
/** Oldest first, up to two months ahead: targets are set ahead, pay and bonus are sent after the month. */
export function monthsToLook(month: string) {
  const [y, m] = month.split("-").map(Number) as [number, number];
  return [-3, -2, -1, 0, 1, 2].map((n) =>
    new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 7),
  );
}
/** SQL 82 writes "Tối 24/12: …" for an evening that is over ("Tối nay" = today, the page's default). */
export function noCountDate(note: string | null | undefined, today: string) {
  const m = /^Tối (\d{2})\/(\d{2}):/.exec(note ?? "");
  if (!m) return "";
  const date = `${today.slice(0, 4)}-${m[2]}-${m[1]}`;
  return date <= today ? date : `${Number(today.slice(0, 4)) - 1}${date.slice(4)}`;
}
