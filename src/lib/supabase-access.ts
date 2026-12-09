// Load the browser-session SDK after hydration, so auth links are observed
// before the SDK consumes their URL fragment. Never import the admin client here.
export async function getSupabase() {
  return (await import("@/integrations/supabase/client")).supabase;
}

export async function getVerifiedUser() {
  const { data, error } = await (await getSupabase()).auth.getUser();
  return error ? null : data.user;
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

let captured: AuthLinkType | undefined;
// Read once, at first call, before the SDK can clear the fragment.
export function captureAuthLink(): AuthLinkType {
  if (captured !== undefined) return captured;
  if (typeof window === "undefined") return null;
  captured = parseAuthLink(window.location.hash);
  return captured;
}
