/**
 * Phone logins (SQL 22): the Auth account's address is a fixed placeholder
 * <0xxxxxxxxx>@sdt.brewsip.invalid that is never mailed. The login page turns a typed phone number
 * into that address; everywhere else the address is shown as the phone number.
 */
export const PHONE_LOGIN_DOMAIN = "sdt.brewsip.invalid";

/** 0912 345 678, 0912.345.678, +84 912 345 678, 84912345678 → "0912345678"; "" when not a VN phone. */
export function normalizePhone(raw: string) {
  if (/[a-z@]/i.test(raw)) return "";
  let digits = raw.replace(/\D/g, "");
  if (/^84\d{9}$/.test(digits)) digits = `0${digits.slice(2)}`;
  return /^0\d{9}$/.test(digits) ? digits : "";
}

/** What to hand to signInWithPassword as the email: the placeholder for a phone, else the text. */
export function loginIdentifier(input: string) {
  const phone = normalizePhone(input.trim());
  return phone ? `${phone}@${PHONE_LOGIN_DOMAIN}` : input.trim();
}

export function isPhoneLogin(email: string | null | undefined) {
  return !!email && email.toLowerCase().endsWith(`@${PHONE_LOGIN_DOMAIN}`);
}

/** Login as people see it: the phone number for phone logins, else the email. */
export function displayLogin(email: string | null | undefined) {
  if (!email) return "";
  return isPhoneLogin(email) ? email.split("@")[0]! : email;
}

/** True while the account still has a temporary password set by a manager. */
export function mustChangePassword(user: { app_metadata?: Record<string, unknown> } | null) {
  return user?.app_metadata?.["must_change_password"] === true;
}

export type LoginStatus = {
  employee_id: string;
  has_login: boolean;
  login: string | null;
  login_kind: "phone" | "email" | null;
  must_change: boolean;
  can_manage: boolean;
  phone_ok: boolean;
};
export type TempPassword = { login: string; temp_password: string };

/** Where to go after login: only an in-app path ("/..."), never another site ("//x", "https://…"). */
export function safeNext(next: unknown): string | undefined {
  if (typeof next !== "string" || next.length > 300) return undefined;
  if (!next.startsWith("/") || next.startsWith("//") || next.startsWith("/\\")) return undefined;
  if (next.startsWith("/login")) return undefined;
  return next;
}
