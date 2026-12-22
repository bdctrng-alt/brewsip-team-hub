import type { SupabaseClient } from "@supabase/supabase-js";

/**
 * Database version checks ("contract") hardly ever change, so a good answer is remembered for a few
 * minutes instead of costing one more round trip on every request. Failures are never remembered.
 */
const TTL = 5 * 60_000;
const seen = new Map<string, { value: unknown; at: number }>();

/** For tests: each one starts with nothing remembered. */
export const forgetContracts = () => seen.clear();

export async function contractOf(
  ctx: { supabase: SupabaseClient; target?: string },
  name: string,
): Promise<{ data: unknown; error: unknown }> {
  const key = ctx.target ? `${ctx.target}:${name}` : "";
  const hit = key ? seen.get(key) : undefined;
  if (hit && Date.now() - hit.at < TTL) return { data: hit.value, error: null };
  const r = await ctx.supabase.rpc(name);
  if (key && !r.error && r.data !== null) seen.set(key, { value: r.data, at: Date.now() });
  return { data: r.data, error: r.error };
}
