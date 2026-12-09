// Load the browser-session SDK after hydration, so auth links are observed
// before the SDK consumes their URL fragment. Never import the admin client here.
export async function getSupabase() {
  return (await import("@/integrations/supabase/client")).supabase;
}

export const VERIFY_TIMEOUT_MS = 8000;

// Verify with auth.getUser(); a slow or failed check resolves to null instead of hanging.
export async function getVerifiedUser(timeoutMs = VERIFY_TIMEOUT_MS) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<null>((resolve) => {
    timer = setTimeout(() => resolve(null), timeoutMs);
  });
  const check = (async () => {
    const { data, error } = await (await getSupabase()).auth.getUser();
    return error ? null : data.user;
  })().catch(() => null);
  try {
    return await Promise.race([check, timeout]);
  } finally {
    clearTimeout(timer);
  }
}

export type AuthLinkType = "invite" | "recovery" | null;

// Classify an auth email link from its URL fragment. Only the type is kept;
// tokens are never stored, logged or returned.
export function parseAuthLink(hash: string): AuthLinkType {
  const fragment = new URLSearchParams(hash.replace(/^#/, ""));
  if (!fragment.get("access_token") || !fragment.get("refresh_token")) return null;
  const type = fragment.get("type");
  return type === "invite" || type === "recovery" ? type : null;
}

// Only a flag survives reloads (tab-scoped sessionStorage); tokens are never stored.
const INVITE_FLAG = "brewsip.invite-pending";

function flagStore(): Storage | null {
  try {
    return typeof window === "undefined" ? null : window.sessionStorage;
  } catch {
    return null;
  }
}

export function hasPendingInvite(): boolean {
  return flagStore()?.getItem(INVITE_FLAG) === "1";
}

export function clearPendingInvite() {
  flagStore()?.removeItem(INVITE_FLAG);
}

let captured: AuthLinkType | undefined;
// Read once, at first call, before the SDK can clear the fragment.
export function captureAuthLink(): AuthLinkType {
  if (captured !== undefined) return captured;
  if (typeof window === "undefined") return null;
  captured = parseAuthLink(window.location.hash);
  if (captured === "invite") flagStore()?.setItem(INVITE_FLAG, "1");
  if (captured === "recovery") clearPendingInvite();
  return captured;
}
