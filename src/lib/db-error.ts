/** Database guards raise readable Vietnamese messages; keep them, never leak SQL details. */
export function fail(error: { message?: string } | null, message: string) {
  if (!error) return;
  const own = error.message && /[À-ỹ]/.test(error.message) ? error.message : "";
  throw new Error(own || message);
}
