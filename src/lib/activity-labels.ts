/** Plain-Vietnamese wording for audit log rows (display only). */
export const ACTIONS: Record<string, string> = {
  INSERT: "Thêm",
  UPDATE: "Sửa",
  DELETE: "Xóa",
  account_linked: "Gắn tài khoản cho",
  account_locked: "Khóa tài khoản",
  account_reactivated: "Mở lại tài khoản",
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
