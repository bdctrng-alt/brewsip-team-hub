import {
  LayoutDashboard,
  Users,
  BookOpen,
  ClipboardCheck,
  TriangleAlert,
  Trophy,
  History,
  TrendingUp,
  Settings,
  type LucideIcon,
} from "lucide-react";

export type NavItem = { title: string; url: string; icon: LucideIcon; desc: string };

export const NAV_ITEMS = [
  { title: "Tổng quan", url: "/", icon: LayoutDashboard, desc: "Tình hình nhân sự toàn chuỗi" },
  { title: "Nhân sự", url: "/nhan-su", icon: Users, desc: "Hồ sơ nhân viên theo cửa hàng" },
  { title: "Đào tạo", url: "/dao-tao", icon: BookOpen, desc: "Thư viện và tiến độ đào tạo" },
  {
    title: "Checklist ca",
    url: "/checklist-ca",
    icon: ClipboardCheck,
    desc: "Checklist mở ca, giao ca, đóng ca",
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

export const ROLES = [
  { key: "owner", label: "Chủ thương hiệu", desc: "Quản trị và phê duyệt toàn hệ thống" },
  {
    key: "operating_partner",
    label: "Operating Partner",
    desc: "Tuyển dụng, điều hành và giám sát cửa hàng được giao; duyệt khi được Owner ủy quyền",
  },
  {
    key: "partner",
    label: "Đối tác giám sát",
    desc: "Theo dõi báo cáo và kết quả kinh doanh; đề xuất KPI và tăng lương",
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
