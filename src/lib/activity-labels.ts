/** Plain-Vietnamese wording for audit log rows (display only). */
export const ACTIONS: Record<string, string> = {
  INSERT: "Thêm",
  UPDATE: "Sửa",
  DELETE: "Xóa",
  account_linked: "Gắn tài khoản cho",
  account_locked: "Khóa tài khoản",
  account_reactivated: "Mở lại tài khoản",
  stock_access_changed: "Đổi quyền Kho hàng của",
  store_role_changed: "Đổi vai trò tại cửa hàng",
  BOOTSTRAP_OWNER: "Tạo tài khoản chủ",
  login_password_reset: "Đặt lại mật khẩu cho",
  phone_login_created: "Tạo đăng nhập bằng số điện thoại cho",
};

export const TABLES: Record<string, string> = {
  checklist_item_responses: "kết quả checklist",
  checklist_shift_runs: "checklist ca",
  checklist_task_results: "việc trong checklist",
  checklist_template_versions: "mẫu checklist",
  checklist_templates: "mẫu checklist",
  initiative_points: "điểm chủ động",
  checklist_categories: "danh mục checklist",
  employee_compensation: "lương nhân viên",
  employees: "hồ sơ nhân viên",
  monthly_bonus_lines: "dòng bảng thưởng tháng",
  monthly_bonus_sheets: "bảng thưởng tháng",
  monthly_timesheets: "giờ làm tháng",
  performance_reviews: "đánh giá tháng",
  profiles: "tài khoản",
  raise_proposals: "đề xuất tăng lương",
  revenue_bonus_shares: "chia thưởng doanh thu",
  revenue_kpis: "mục tiêu doanh thu",
  shift_bonus_awards: "thưởng doanh thu ca",
  shift_run_details: "người làm ca và doanh thu ca",
  stores: "cửa hàng",
  training_assignments: "phân công đào tạo",
  training_completions: "lượt học xong",
  training_material_versions: "tài liệu đào tạo",
  training_materials: "tài liệu đào tạo",
  training_categories: "danh mục đào tạo",
  user_roles: "vai trò",
  stock_keepers: "nhân viên",
  user_store_access: "quyền tại cửa hàng",
  violation_records: "biên bản vi phạm",
  violation_rules: "quy tắc vi phạm",
  violation_categories: "danh mục vi phạm",
  account_invitations: "lời mời đăng nhập",
  attendance_corrections: "sửa chấm công",
  attendance_records: "chấm công",
  employee_store_links: "cửa hàng của nhân viên",
  kiosk_devices: "máy chấm công",
  payroll_lines: "dòng bảng lương",
  payroll_sheets: "bảng lương",
  salary_advances: "ứng lương",
  schedule_assignments: "lịch làm",
  schedule_weeks: "lịch tuần",
  shift_registrations: "đăng ký ca",
  shift_types: "khung ca",
  training_material_stores: "cửa hàng dùng tài liệu",
};

export function describeActivity(action: string, table: string) {
  const a = ACTIONS[action] ?? action;
  const t = TABLES[table] ?? table;
  // Account actions already name the thing they act on.
  if (
    ["account_locked", "account_reactivated", "BOOTSTRAP_OWNER", "store_role_changed"].includes(
      action,
    )
  )
    return a;
  return `${a} ${t}`;
}

/** Field names in "Lịch sử thay đổi" → "Xem chi tiết". */
const FIELDS: Record<string, string> = {
  full_name: "Họ tên",
  employee_code: "Mã nhân viên",
  phone: "Số điện thoại",
  position: "Vị trí",
  employment_type: "Loại hợp đồng",
  start_date: "Ngày vào làm",
  end_date: "Ngày nghỉ việc",
  date_of_birth: "Ngày sinh",
  status: "Trạng thái",
  is_active: "Đang hoạt động",
  is_probation: "Thử việc",
  store_id: "Mã cửa hàng",
  store_name: "Tên cửa hàng",
  address: "Địa chỉ",
  user_id: "Mã tài khoản",
  role: "Vai trò",
  can_view_compensation: "Được xem lương",
  can_approve: "Được duyệt thay Owner",
  base_salary: "Lương tháng",
  hourly_rate: "Lương theo giờ",
  email: "Email",
  note: "Ghi chú",
  reason: "Lý do",
  effective_date: "Áp dụng từ ngày",
};
const VALUES: Record<string, string> = {
  true: "có",
  false: "không",
  active: "Đang làm",
  inactive: "Tạm ngừng",
  resigned: "Đã nghỉ việc",
  part_time: "Part-time",
  full_time: "Full-time",
  owner: "Owner",
  operating_partner: "Operating Partner",
  partner: "Partner",
  manager: "Quản lý",
  shift_leader: "Trưởng ca",
  staff: "Nhân viên",
};
export const auditField = (f: string) => FIELDS[f] ?? f;
export function auditValue(v: string | null) {
  if (v === null || v === "") return "(trống)";
  const day = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v);
  return VALUES[v] ?? (day ? `${day[3]}/${day[2]}/${day[1]}` : v);
}
