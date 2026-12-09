export function authError(code?: string) {
  if (code === "invalid_credentials") return "Email hoặc mật khẩu không đúng.";
  if (code === "email_not_confirmed")
    return "Email chưa được xác nhận. Vui lòng liên hệ người quản lý tài khoản.";
  if (code === "over_request_rate_limit" || code === "over_email_send_rate_limit")
    return "Bạn đã thử quá nhiều lần. Vui lòng thử lại sau.";
  return "Không thể hoàn tất yêu cầu. Vui lòng kiểm tra kết nối và thử lại.";
}
export function passwordError(password: string, confirmation: string) {
  if (password.length < 8) return "Mật khẩu mới cần ít nhất 8 ký tự.";
  if (password !== confirmation) return "Hai mật khẩu không khớp.";
  return "";
}
