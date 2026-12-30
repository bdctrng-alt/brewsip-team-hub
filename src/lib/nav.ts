import {
  LayoutDashboard,
  Users,
  BookOpen,
  ClipboardCheck,
  Package,
  TriangleAlert,
  Trophy,
  History,
  TrendingUp,
  Settings,
  CalendarDays,
  QrCode,
  Wallet,
  type LucideIcon,
} from "lucide-react";

import type { Access } from "./access";
import { can, isFrontline } from "./access";

/** The headings of the menu for Quản lý and above, in this order. */
export const NAV_GROUPS = {
  day: "Hằng ngày",
  people: "Nhân viên",
  money: "Lương và thưởng",
  system: "Hệ thống",
} as const;
export type NavItem = {
  title: string;
  url: string;
  icon: LucideIcon;
  desc: string;
  group: keyof typeof NAV_GROUPS;
};

export const NAV_ITEMS = [
  {
    title: "Tổng quan",
    url: "/",
    icon: LayoutDashboard,
    desc: "Tình hình chung của cửa hàng",
    group: "day",
  },
  {
    title: "Nhân sự",
    url: "/nhan-su",
    icon: Users,
    desc: "Hồ sơ nhân viên theo cửa hàng",
    group: "people",
  },
  {
    title: "Đào tạo",
    url: "/dao-tao",
    icon: BookOpen,
    desc: "Thư viện và tiến độ đào tạo",
    group: "people",
  },
  {
    title: "Lịch làm",
    url: "/lich-lam",
    icon: CalendarDays,
    desc: "Đăng ký ca, xếp lịch và xem lịch làm",
    group: "day",
  },
  {
    title: "Chấm công",
    url: "/cham-cong",
    icon: QrCode,
    desc: "Vào ca / Ra ca bằng mã QR ở quầy",
    group: "day",
  },
  {
    title: "Checklist ca",
    url: "/checklist-ca",
    icon: ClipboardCheck,
    desc: "Việc của ca sáng, chiều, tối và việc tồn đọng",
    group: "day",
  },
  {
    title: "Kho hàng",
    url: "/kho",
    icon: Package,
    desc: "Nhập hàng, xuất hàng và kiểm hàng cuối ngày",
    group: "day",
  },
  {
    title: "Vi phạm",
    url: "/vi-pham",
    icon: TriangleAlert,
    desc: "Biên bản vi phạm và giải trình",
    group: "people",
  },
  {
    title: "KPI & Thưởng",
    url: "/kpi-thuong",
    icon: Trophy,
    desc: "Chỉ số KPI và thưởng hàng tháng",
    group: "money",
  },
  {
    title: "Bảng lương",
    url: "/bang-luong",
    icon: Wallet,
    desc: "Bảng lương tháng và phiếu lương",
    group: "money",
  },
  {
    title: "Lịch sử đánh giá",
    url: "/lich-su-danh-gia",
    icon: History,
    desc: "Các kỳ đánh giá đã thực hiện",
    group: "people",
  },
  {
    title: "Xét tăng lương",
    url: "/xet-tang-luong",
    icon: TrendingUp,
    desc: "Đề xuất và phê duyệt tăng lương",
    group: "money",
  },
  {
    title: "Cài đặt",
    url: "/cai-dat",
    icon: Settings,
    desc: "Cửa hàng, vai trò và phân quyền",
    group: "system",
  },
] as const satisfies readonly NavItem[];

/** Pages Nhân viên / Trưởng ca use every day; the rest of their menu sits under "Thêm". */
const DAILY = ["/", "/lich-lam", "/cham-cong", "/checklist-ca", "/kho", "/bang-luong"];
export function navFor(access: Access | null) {
  const items = NAV_ITEMS.filter((i) => canOpenPage(access, i.url));
  if (!isFrontline(access)) return { main: items, more: [] };
  return {
    main: items.filter((i) => DAILY.includes(i.url)),
    more: items.filter((i) => !DAILY.includes(i.url)),
  };
}

/** Bottom of the screen on a phone, within reach of the thumb; the rest is behind "Menu". */
const BAR = {
  frontline: ["/", "/cham-cong", "/checklist-ca", "/kho"],
  manager: ["/", "/lich-lam", "/checklist-ca", "/kho"],
};
export function barFor(access: Access | null) {
  const { main } = navFor(access);
  return BAR[isFrontline(access) ? "frontline" : "manager"].flatMap(
    (url) => main.find((i) => i.url === url) ?? [],
  );
}

export const ROLES = [
  { key: "owner", label: "Chủ thương hiệu", desc: "Quản trị và phê duyệt toàn hệ thống" },
  {
    key: "operating_partner",
    label: "Operating Partner",
    desc: "Tuyển dụng, điều hành và giám sát cửa hàng được giao; xem và lập bảng lương; duyệt khi được Owner ủy quyền",
  },
  {
    key: "partner",
    label: "Đối tác giám sát",
    desc: "Theo dõi báo cáo và kết quả kinh doanh; đề xuất KPI; sửa lương, duyệt tăng lương và bảng lương",
  },
  {
    key: "manager",
    label: "Quản lý cửa hàng",
    desc: "Quản lý nhân sự và vận hành cửa hàng; đề xuất cần cấp trên duyệt",
  },
  {
    key: "shift_leader",
    label: "Trưởng ca",
    desc: "Điều hành ca, thực hiện và kiểm soát công việc",
  },
  {
    key: "staff",
    label: "Nhân viên",
    desc: "Thực hiện công việc, học tập và theo dõi kết quả cá nhân",
  },
];

/**
 * L6: which pages a role may open. Hides menu items and blocks direct URLs in the app shell;
 * the database still checks every read and write on its own.
 */
export function canOpenPage(access: Access | null, url: string) {
  if (!access?.active) return false;
  if (access.owner) return true;
  const stores = access.stores.filter((s) => s.is_active).map((s) => s.id);
  const any = (p: Parameters<typeof can>[1]) => stores.some((id) => can(access, p, id));
  switch (url) {
    case "/cai-dat":
      return false;
    case "/xet-tang-luong":
      return any("raises.propose") || any("raises.decide");
    default:
      return true;
  }
}
