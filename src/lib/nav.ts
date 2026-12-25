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

export type NavItem = { title: string; url: string; icon: LucideIcon; desc: string };

export const NAV_ITEMS = [
  { title: "Tổng quan", url: "/", icon: LayoutDashboard, desc: "Tình hình chung của cửa hàng" },
  { title: "Nhân sự", url: "/nhan-su", icon: Users, desc: "Hồ sơ nhân viên theo cửa hàng" },
  { title: "Đào tạo", url: "/dao-tao", icon: BookOpen, desc: "Thư viện và tiến độ đào tạo" },
  {
    title: "Lịch làm",
    url: "/lich-lam",
    icon: CalendarDays,
    desc: "Đăng ký ca, xếp lịch và xem lịch làm",
  },
  {
    title: "Chấm công",
    url: "/cham-cong",
    icon: QrCode,
    desc: "Vào ca / Ra ca bằng mã QR ở quầy",
  },
  {
    title: "Checklist ca",
    url: "/checklist-ca",
    icon: ClipboardCheck,
    desc: "Việc của ca sáng, chiều, tối và việc tồn đọng",
  },
  {
    title: "Kho hàng",
    url: "/kho",
    icon: Package,
    desc: "Nhập hàng, xuất hàng và kiểm hàng cuối ngày",
  },
  {
    title: "Vi phạm",
    url: "/vi-pham",
    icon: TriangleAlert,
    desc: "Biên bản vi phạm và giải trình",
  },
  {
    title: "KPI & Thưởng",
    url: "/kpi-thuong",
    icon: Trophy,
    desc: "Chỉ số KPI và thưởng hàng tháng",
  },
  {
    title: "Bảng lương",
    url: "/bang-luong",
    icon: Wallet,
    desc: "Bảng lương tháng và phiếu lương",
  },
  {
    title: "Lịch sử đánh giá",
    url: "/lich-su-danh-gia",
    icon: History,
    desc: "Các kỳ đánh giá đã thực hiện",
  },
  {
    title: "Xét tăng lương",
    url: "/xet-tang-luong",
    icon: TrendingUp,
    desc: "Đề xuất và phê duyệt tăng lương",
  },
  { title: "Cài đặt", url: "/cai-dat", icon: Settings, desc: "Cửa hàng, vai trò và phân quyền" },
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
