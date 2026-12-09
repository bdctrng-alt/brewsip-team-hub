// Load the browser-session SDK after hydration, so recovery links are observed
// before the SDK consumes their URL fragment. Never import the admin client here.
export async function getSupabase() {
  return (await import("@/integrations/supabase/client")).supabase;
}

export async function getVerifiedUser() {
  const { data, error } = await (await getSupabase()).auth.getUser();
  return error ? null : data.user;
}
