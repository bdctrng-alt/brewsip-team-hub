/** Database guards raise readable Vietnamese messages; keep them, never leak SQL details. */
export function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  // The tab was renamed on 2026-12-29; the database text still has its old name.
  throw new Error((own || message).replace("Lịch làm → Chấm công", "Lịch làm → Duyệt công"));
}
