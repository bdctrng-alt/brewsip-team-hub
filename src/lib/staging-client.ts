import { createClient } from "@supabase/supabase-js";
import { brokeredPreviewStorage } from "@/integrations/supabase/previewAuthStorage";
import { STAGING_URL, isStagingTarget } from "./access";

// Browser client for a separate Staging build only (VITE_BREWSIP_TARGET=staging).
// The Lovable-generated Production client is untouched; a normal build never loads this.
export function createStagingBrowserClient() {
  const key = import.meta.env["VITE_BREWSIP_STAGING_PUBLISHABLE_KEY"] as string | undefined;
  if (!isStagingTarget(STAGING_URL, key)) throw new Error("Thiếu khóa publishable của Staging.");
  return createClient(STAGING_URL, key!, {
    auth: { storage: brokeredPreviewStorage(), persistSession: true, autoRefreshToken: true },
  });
}
