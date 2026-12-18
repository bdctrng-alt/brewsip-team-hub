const STATUS_LABEL: Record<string, string> = {
  active: "Đang làm",
  inactive: "Tạm ngừng",
  resigned: "Đã nghỉ việc",
};
export const statusLabel = (s: string | null) => (s ? (STATUS_LABEL[s] ?? s) : "—");

/** "2001-02-03" → "03/02/2001"; empty → "Chưa nhập". */
export function formatDay(value: string | null | undefined) {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(value ?? "");
  return m ? `${m[3]}/${m[2]}/${m[1]}` : "Chưa nhập";
}

/** One line of profile history in plain words (the database stores INSERT/UPDATE/DELETE). */
export function historyText(h: {
  action: string;
  old_status: string | null;
  new_status: string | null;
}) {
  const action = h.action.toUpperCase();
  if (action === "INSERT") return `Tạo hồ sơ · ${statusLabel(h.new_status)}`;
  if (action === "DELETE") return "Xóa hồ sơ";
  if (h.old_status && h.new_status && h.old_status !== h.new_status)
    return `Đổi trạng thái: ${statusLabel(h.old_status)} → ${statusLabel(h.new_status)}`;
  return "Cập nhật thông tin hồ sơ";
}
