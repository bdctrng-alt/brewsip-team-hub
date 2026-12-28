import { mustChangePassword } from "./phone-login";

// Load the browser-session SDK after hydration, so auth links are observed
// before the SDK consumes their URL fragment. Never import the admin client here.
let stagingClient: ReturnType<typeof import("./staging-client").createStagingBrowserClient> | null =
  null;
export const IS_STAGING_BUILD = import.meta.env["VITE_BREWSIP_TARGET"] === "staging";
export async function getSupabase() {
  // A Staging build signs in against Staging so V1 server functions accept its tokens.
  if (IS_STAGING_BUILD) {
    stagingClient ??= (await import("./staging-client")).createStagingBrowserClient();
    return stagingClient as unknown as typeof import("@/integrations/supabase/client").supabase;
  }
  return (await import("@/integrations/supabase/client")).supabase;
}

export const VERIFY_TIMEOUT_MS = 4000;
const LINK_TIMEOUT_MS = 8000;

type User = import("@supabase/supabase-js").User;
type Client = Awaited<ReturnType<typeof getSupabase>>;

/** The app's own files or this phone's storage could not be reached, so nobody can say who is signed in. */
export class SessionUnknownError extends Error {
  constructor() {
    super("Mạng đang yếu, chưa mở được ứng dụng. Bạn vẫn đang đăng nhập.");
    this.name = "SessionUnknownError";
  }
}

// The user of the session saved on this phone, read without the network: getSession() may first
// wait up to 30 seconds for a token refresh, and answers "no session" when that refresh fails.
function storedUser(supabase: Client): User | null {
  try {
    const key = (supabase as unknown as { storageKey: string }).storageKey;
    const saved = JSON.parse(store("localStorage")?.getItem(key) ?? "null");
    return saved?.refresh_token && saved.user?.id ? saved.user : null;
  } catch {
    return null;
  }
}

// No answer (weak network, auth server slow or down) is not a refusal.
function noAnswer(error: { name?: string; status?: number | undefined }) {
  return (
    ["AuthRetryableFetchError", "AuthUnknownError", "AuthRefreshDiscardedError"].includes(
      error.name ?? "",
    ) ||
    error.status === 429 ||
    (error.status ?? 0) >= 500
  );
}

// Verify with auth.getUser(). Only a real refusal or having no session gives null. When the auth
// server does not answer in time, the user saved on this phone is used: this decides what to show,
// and the server still checks the session (and a locked account) before giving any data.
// Concurrent callers (provider + route guard) share one in-flight check.
let inflight: Promise<User | null> | null = null;
export function getVerifiedUser(timeoutMs?: number) {
  inflight ??= verifyOnce(timeoutMs).finally(() => {
    inflight = null;
  });
  return inflight;
}

// The last verified user, so that moving between pages does not wait for the auth server each
// time. It only decides what to show: every server function and RLS still check the session.
const TRUST_MS = 10 * 60_000;
const RECHECK_MS = 30_000;
let known: { user: User; at: number } | null = null;
let revision = 0;
/** After signing out or an account change: the next page asks the auth server again. */
export function forgetVerifiedUser() {
  known = null;
  revision++;
}
/**
 * For the page guard. Answers at once when this browser session's user was verified in the last
 * 10 minutes, and checks again in the background; a failed check makes the next page wait for a
 * full one. A temporary-password mark is never trusted from memory, because it gets cleared.
 */
export async function getKnownUser() {
  const last = known;
  const age = last ? Date.now() - last.at : Infinity;
  if (!last || age > TRUST_MS || mustChangePassword(last.user)) return getVerifiedUser();
  const supabase = await getSupabase().catch(() => null);
  if (known !== last || !supabase || storedUser(supabase)?.id !== last.user.id)
    return getVerifiedUser();
  if (age > RECHECK_MS) void getVerifiedUser().catch(() => {});
  return last.user;
}
async function verifyOnce(timeoutMs?: number): Promise<User | null> {
  const asked = revision;
  // While an email link is being exchanged, the saved session may belong to someone else.
  const link = captureAuthLink() !== null;
  let supabase: Client | undefined;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<undefined>((resolve) => {
    timer = setTimeout(
      () => resolve(undefined),
      timeoutMs ?? (link ? LINK_TIMEOUT_MS : VERIFY_TIMEOUT_MS),
    );
  });
  // undefined = no answer. A late answer still counts for the next page.
  const check = (async () => {
    supabase = await getSupabase();
    const { data, error } = await supabase.auth.getUser();
    if (error && noAnswer(error)) return undefined;
    const user = error ? null : data.user;
    if (asked === revision) known = user && { user, at: Date.now() };
    return user;
  })().catch(() => undefined);
  try {
    const answer = await Promise.race([check, timeout]);
    if (answer !== undefined) return answer;
  } finally {
    clearTimeout(timer);
  }
  if (link) return null;
  if (!supabase) throw new SessionUnknownError();
  const user = storedUser(supabase);
  // Remembered as already due for a check, so the next page asks again without waiting for it.
  if (asked === revision && user && known?.user.id !== user.id)
    known = { user, at: Date.now() - RECHECK_MS - 1 };
  return user;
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

// Pending invites are shared across tabs as localStorage flags keyed by verified
// user ID ({ [userId]: 1 }); tokens or other sensitive data are never stored.
// A freshly captured link is marked tab-locally until getUser() names its user.
// UI routing only: RLS remains the access control.
export const INVITE_FLAGS = "brewsip.invite-pending";
const INVITE_LINK = "brewsip.invite-link";

function store(kind: "localStorage" | "sessionStorage"): Storage | null {
  try {
    return typeof window === "undefined" ? null : window[kind];
  } catch {
    return null;
  }
}

function readFlags(): Record<string, 1> {
  try {
    const raw = JSON.parse(store("localStorage")?.getItem(INVITE_FLAGS) ?? "{}");
    return raw && typeof raw === "object" && !Array.isArray(raw) ? raw : {};
  } catch {
    return {};
  }
}

function writeFlags(flags: Record<string, 1>) {
  const ls = store("localStorage");
  if (Object.keys(flags).length) ls?.setItem(INVITE_FLAGS, JSON.stringify(flags));
  else ls?.removeItem(INVITE_FLAGS);
}

// Bind an unbound invite link in this tab to the verified user.
export function bindPendingInvite(userId: string) {
  const ss = store("sessionStorage");
  if (ss?.getItem(INVITE_LINK) !== "1") return;
  writeFlags({ ...readFlags(), [userId]: 1 });
  ss.removeItem(INVITE_LINK);
}

export function hasPendingInvite(userId: string | null | undefined): boolean {
  return !!userId && readFlags()[userId] === 1;
}

let captured: AuthLinkType | undefined;

// Mark the one-time link as consumed only after the invite flow fully succeeds.
// null means "captured, no active auth link"; undefined means "not captured yet".
export function clearCapturedAuthLink() {
  captured = null;
  store("sessionStorage")?.removeItem(INVITE_LINK);
}

// Call only after the password update and sign-out both succeeded.
export function clearPendingInvite(userId: string) {
  const flags = readFlags();
  delete flags[userId];
  writeFlags(flags);
  clearCapturedAuthLink();
}

// Read once, at first call, before the SDK can clear the fragment.
export function captureAuthLink(): AuthLinkType {
  if (captured !== undefined) return captured;
  if (typeof window === "undefined") return null;
  captured = parseAuthLink(window.location.hash);
  if (captured === "invite") store("sessionStorage")?.setItem(INVITE_LINK, "1");
  if (captured === "recovery") store("sessionStorage")?.removeItem(INVITE_LINK);
  return captured;
}
