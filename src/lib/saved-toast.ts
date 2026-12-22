import { toast } from "sonner";

/**
 * Every save hook of the app answers with "" / { ok: true } / { saved: true } on success and an
 * error text / { ok: false } / { saved: false } on failure. Anything else is not a save (QR punch…).
 */
export function isSaved(data: unknown) {
  if (data === "") return true;
  if (typeof data !== "object" || data === null) return false;
  const d = data as { ok?: unknown; saved?: unknown };
  return d.ok === true || d.saved === true;
}

/** One small "Đã lưu." at the bottom of the screen after every save; the same one is reused. */
export function notifySaved(data: unknown, quiet: boolean) {
  if (!quiet && isSaved(data)) toast.success("Đã lưu.", { id: "saved", duration: 2500 });
}
