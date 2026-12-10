import { createServerFn, createMiddleware } from "@tanstack/react-start";
import { z } from "zod";
import { employeeInput } from "./access";

// Session is transported only in a same-origin header; the server verifies getUser.
export const attachSession = createMiddleware({ type: "function" }).client(async ({ next }) => {
  const { getSupabase } = await import("./supabase-access");
  const { data } = await (await getSupabase()).auth.getSession();
  return next({
    headers: data.session ? { Authorization: `Bearer ${data.session.access_token}` } : {},
  });
});
export const loadAccess = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => {
    const { v1Caller } = await import("./v1.server");
    try {
      return { access: (await v1Caller()).access, error: "" };
    } catch (error) {
      return {
        access: null,
        error: error instanceof Error ? error.message : "Không tải được quyền V1.",
      };
    }
  });
export const listEmployees = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(
    z.object({
      store: z.uuid().optional(),
      q: z.string().max(200).optional(),
      status: z.enum(["active", "inactive", "resigned"]).optional(),
      type: z.enum(["part_time", "full_time"]).optional(),
      page: z.number().int().positive().optional(),
    }),
  )
  .handler(async ({ data }) => (await import("./v1.server")).readEmployees(data));
export const saveEmployee = createServerFn({ method: "POST" })
  .middleware([attachSession])
  .inputValidator(employeeInput)
  .handler(async ({ data }) => (await import("./v1.server")).writeEmployee(data));
export const getDashboard = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ store: z.uuid().optional() }))
  .handler(async ({ data }) => (await import("./v1.server")).readDashboard(data.store));

export const getMyPay = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .handler(async () => (await import("./v1.server")).readMyPay());

export const getEmployeeHistory = createServerFn({ method: "GET" })
  .middleware([attachSession])
  .inputValidator(z.object({ id: z.uuid() }))
  .handler(async ({ data }) => {
    const { supabase } = await (await import("./v1.server")).v1Caller();
    const result = await supabase.rpc("employee_history", { _employee: data.id });
    if (result.error) throw new Error("Không tải được lịch sử nhân viên.");
    return result.data as {
      id: string;
      action: string;
      created_at: string;
      old_status: string | null;
      new_status: string | null;
    }[];
  });
