import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { useRouter } from "@tanstack/react-router";
import type { User } from "@supabase/supabase-js";
import {
  captureAuthLink,
  clearPendingInvite,
  getSupabase,
  getVerifiedUser,
  hasPendingInvite,
} from "@/lib/supabase-access";

type Profile = { full_name: string | null; phone: string | null; is_active: boolean };
type AuthState = {
  user: User | null;
  profile: Profile | null;
  loading: boolean;
  profileError: string;
  recovery: boolean;
  invite: boolean;
};
const AuthContext = createContext<AuthState | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<User | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [loading, setLoading] = useState(true);
  const [profileError, setProfileError] = useState("");
  const [recovery, setRecovery] = useState(false);
  const [invite, setInvite] = useState(false);
  const router = useRouter();
  const queryClient = useQueryClient();

  useEffect(() => {
    let alive = true;
    let revision = 0;
    // Captured before the SDK loads; invite and recovery are kept separate.
    const link = captureAuthLink();
    const recoveryLink = link === "recovery";
    const inviteLink = link === "invite" || hasPendingInvite();
    let unsubscribe = () => {};
    const verify = async () => {
      const current = ++revision;
      try {
        const verifiedUser = await getVerifiedUser();
        if (alive && current === revision) {
          setUser(verifiedUser);
          if (verifiedUser && inviteLink) {
            setInvite(true);
            if (window.location.pathname !== "/accept-invite")
              void router.navigate({ to: "/accept-invite", replace: true });
          }
          if (!verifiedUser) clearPendingInvite();
          setLoading(false);
        }
      } catch {
        if (alive && current === revision) {
          setUser(null);
          setLoading(false);
        }
      }
    };
    void getSupabase()
      .then((supabase) => {
        if (!alive) return;
        const {
          data: { subscription },
        } = supabase.auth.onAuthStateChange((event) => {
          if (!alive) return;
          if (event === "PASSWORD_RECOVERY" && recoveryLink) setRecovery(true);
          if (event === "SIGNED_OUT") {
            ++revision;
            setUser(null);
            setProfile(null);
            setRecovery(false);
            setInvite(false);
            clearPendingInvite();
            setLoading(false);
            queryClient.clear();
          }
          // Do not await Supabase calls inside its auth callback (session lock).
          if (
            ["INITIAL_SESSION", "SIGNED_IN", "USER_UPDATED", "PASSWORD_RECOVERY"].includes(event)
          ) {
            queueMicrotask(() => {
              if (alive) void verify();
            });
          }
          if (["SIGNED_IN", "SIGNED_OUT", "USER_UPDATED"].includes(event)) {
            queueMicrotask(() => {
              if (alive) void router.invalidate();
            });
          }
        });
        unsubscribe = () => subscription.unsubscribe();
        void verify();
      })
      .catch(() => {
        if (alive) setLoading(false);
      });
    return () => {
      alive = false;
      unsubscribe();
    };
  }, [router, queryClient]);

  useEffect(() => {
    let alive = true;
    setProfile(null);
    setProfileError("");
    if (user) {
      void getSupabase()
        .then((supabase) =>
          supabase
            .from("profiles")
            .select("full_name,phone,is_active")
            .eq("id", user.id)
            .maybeSingle(),
        )
        .then(({ data, error }) => {
          if (alive) {
            setProfile(data);
            setProfileError(error ? "Không tải được hồ sơ tài khoản." : "");
          }
        })
        .catch(() => {
          if (alive) setProfileError("Không tải được hồ sơ tài khoản.");
        });
    }
    return () => {
      alive = false;
    };
  }, [user]);

  return (
    <AuthContext.Provider value={{ user, profile, loading, profileError, recovery, invite }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const value = useContext(AuthContext);
  if (!value) throw new Error("useAuth requires AuthProvider");
  return value;
}
