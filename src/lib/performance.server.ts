import { stagingCaller } from "./v1.server";
import { can } from "./access";
import {
  canManageRule,
  type Rule,
  type Violation,
  type Event,
  type Evidence,
  type MetricResult,
  type Review,
  type ruleInput,
  type reportInput,
  type decisionInput,
  type explanationInput,
  type reviewInput,
  type metricFilter,
} from "./performance";
import type { z } from "zod";
async function caller() {
  const ctx = await stagingCaller();
  const p = await ctx.supabase.rpc("brewsip_performance_contract");
  if (p.error || p.data !== 3)
    throw new Error("Vi phạm và KPI đang khóa: Staging chưa có SQL và Storage đã nghiệm thu.");
  return ctx;
}
function fail(error: unknown, message: string) {
  if (error) throw new Error(message);
}
export async function readViolations(input: {
  store?: string | undefined;
  employee?: string | undefined;
  status?: string | undefined;
  from?: string | undefined;
  to?: string | undefined;
  page: number;
}) {
  const { supabase } = await caller();
  const page = Math.min(10000, input.page);
  let q = supabase
    .from("violation_records")
    .select(
      "id,store_id,employee_id,violation_rule_id,incident_date,description,status,reported_by,employee_explanation,approved_by,approved_at,updated_at,rule_snapshot",
      { count: "exact" },
    )
    .order("incident_date", { ascending: false })
    .order("id")
    .range((page - 1) * 20, page * 20 - 1);
  if (input.store) q = q.eq("store_id", input.store);
  if (input.employee) q = q.eq("employee_id", input.employee);
  if (input.status) q = q.eq("status", input.status);
  if (input.from) q = q.gte("incident_date", input.from);
  if (input.to) q = q.lte("incident_date", input.to);
  let rules = supabase.from("violation_rules").select("*").order("violation_code").limit(501);
  if (input.store) rules = rules.or(`store_id.is.null,store_id.eq.${input.store}`);
  const [r, t, e] = await Promise.all([
    q,
    rules,
    supabase.rpc("brewsip_performance_colleagues", { _store: input.store ?? null }),
  ]);
  fail(r.error || t.error || e.error, "Không tải được vi phạm hoặc danh mục nhân viên.");
  if ((e.data ?? []).length > 500 || (t.data ?? []).length > 500)
    throw new Error("Danh mục vượt 500 hồ sơ; chọn một cửa hàng để thu hẹp phạm vi.");
  return {
    records: (r.data ?? []) as Violation[],
    rules: (t.data ?? []) as Rule[],
    employees: (e.data ?? []) as {
      id: string;
      full_name: string;
      store_id: string;
      own: boolean;
    }[],
    count: r.count ?? 0,
  };
}
export async function writeRule(input: z.infer<typeof ruleInput>) {
  const { supabase, access } = await caller();
  if (!canManageRule(access, input.store_id)) throw new Error("Không có quyền quản lý quy tắc.");
  const { id, expected_updated_at, ...fields } = input;
  if (id) {
    const r = await supabase.from("violation_rules").select("store_id").eq("id", id).single();
    if (
      r.error ||
      !r.data ||
      !canManageRule(access, r.data.store_id) ||
      r.data.store_id !== input.store_id
    )
      throw new Error("Không được chuyển phạm vi quy tắc.");
    if (!expected_updated_at) throw new Error("Cần tải lại phiên bản quy tắc.");
  }
  const q = id
    ? supabase
        .from("violation_rules")
        .update(fields)
        .eq("id", id)
        .eq("updated_at", expected_updated_at!)
    : supabase.from("violation_rules").insert(fields);
  const r = await q.select("id").single();
  fail(r.error, "Không lưu được quy tắc; có thể phiên bản đã thay đổi hoặc mã bị trùng.");
  return { id: r.data?.id as string };
}
export async function reportViolation(input: z.infer<typeof reportInput>) {
  const { supabase, access } = await caller();
  if (!can(access, "violations.report", input.store_id))
    throw new Error("Không có quyền lập biên bản tại cửa hàng này.");
  const e = await supabase.rpc("brewsip_performance_colleagues", { _store: input.store_id });
  fail(e.error, "Không xác minh được nhân viên.");
  if (
    !(e.data ?? []).some(
      (v: { id: string; store_id: string }) =>
        v.id === input.employee_id && v.store_id === input.store_id,
    )
  )
    throw new Error("Nhân viên không thuộc cửa hàng.");
  const r = await supabase.from("violation_records").insert(input).select("id").single();
  fail(r.error, "Không lập được biên bản. Kiểm tra quy tắc và cửa hàng.");
  return { id: r.data?.id as string };
}
export async function readViolation(id: string) {
  const { supabase } = await caller();
  const [r, h, e] = await Promise.all([
    supabase.from("violation_records").select("*").eq("id", id).single(),
    supabase
      .from("violation_record_events")
      .select("id,event_type,actor_id,created_at,from_status,to_status,explanation,reason")
      .eq("violation_record_id", id)
      .order("created_at")
      .limit(200),
    supabase
      .from("violation_evidence")
      .select("id,path,created_by,created_at")
      .eq("violation_record_id", id)
      .order("created_at")
      .limit(50),
  ]);
  fail(
    r.error || h.error || e.error,
    "Không có quyền xem biên bản này hoặc biên bản không tồn tại.",
  );
  return {
    record: r.data as Violation,
    events: (h.data ?? []) as Event[],
    evidence: (e.data ?? []) as Evidence[],
  };
}
export async function decide(input: z.infer<typeof decisionInput>) {
  const { supabase, access } = await caller();
  const r = await supabase
    .from("violation_records")
    .select("store_id,status")
    .eq("id", input.id)
    .single();
  if (r.error || !r.data || !can(access, "violations.approve", r.data.store_id))
    throw new Error("Không có quyền phê duyệt.");
  if (r.data.status !== "pending") throw new Error("Biên bản đã xử lý, không được sửa.");
  const result = await supabase
    .from("violation_records")
    .update({ status: input.status, decision_reason: input.reason })
    .eq("id", input.id)
    .eq("status", "pending")
    .eq("updated_at", input.expected_updated_at)
    .select("id")
    .single();
  fail(result.error, "Không xử lý được biên bản; phiên bản đã thay đổi.");
  return { id: input.id };
}
export async function explain(input: z.infer<typeof explanationInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_explain_violation", {
    _record: input.id,
    _text: input.text,
    _expected_updated_at: input.expected_updated_at,
  });
  fail(r.error, "Không lưu được giải trình: cần biên bản cá nhân đang chờ và phiên bản mới nhất.");
  return { id: input.id };
}
export async function readPerformance(input: z.infer<typeof metricFilter>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_performance", {
    _store: input.store ?? null,
    _employee: input.employee ?? null,
    _from: input.from,
    _to: input.to,
    _page: input.page,
  });
  fail(r.error, "Không tải được chỉ số KPI trong phạm vi cho phép.");
  return r.data as MetricResult;
}
export async function readReviews(input: {
  store?: string | undefined;
  employee?: string | undefined;
  month: string;
  page: number;
}) {
  const { supabase } = await caller();
  let q = supabase
    .from("performance_reviews")
    .select("*", { count: "exact" })
    .eq("month", input.month)
    .order("created_at", { ascending: false })
    .order("id")
    .range((input.page - 1) * 20, input.page * 20 - 1);
  if (input.store) q = q.eq("store_id", input.store);
  if (input.employee) q = q.eq("employee_id", input.employee);
  const r = await q;
  fail(r.error, "Không tải được lịch sử đánh giá.");
  return { reviews: (r.data ?? []) as Review[], count: r.count ?? 0 };
}
export async function writeReview(input: z.infer<typeof reviewInput>) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_save_review", {
    _employee: input.employee_id,
    _month: input.month,
    _note: input.note,
    _supersedes: input.supersedes,
    _reason: input.correction_reason,
  });
  fail(r.error, "Không lưu được đánh giá; kiểm tra quyền và phiên bản mới nhất.");
  return { id: r.data as string };
}
export async function uploadEvidence(data: FormData) {
  const { supabase } = await caller();
  const id = String(data.get("id"));
  const f = data.get("file");
  if (
    !(f instanceof File) ||
    f.size === 0 ||
    f.size > 10 * 1024 * 1024 ||
    !["image/jpeg", "image/png", "image/webp"].includes(f.type)
  )
    throw new Error("Chỉ nhận ảnh JPG, PNG, WebP không quá 10 MB.");
  const bytes = new Uint8Array(await f.slice(0, 12).arrayBuffer());
  const ok =
    f.type === "image/jpeg"
      ? bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255
      : f.type === "image/png"
        ? bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71
        : String.fromCharCode(...bytes.slice(0, 4)) === "RIFF" &&
          String.fromCharCode(...bytes.slice(8, 12)) === "WEBP";
  if (!ok) throw new Error("Nội dung tệp không phải ảnh hợp lệ.");
  const r = await supabase
    .from("violation_records")
    .select("store_id,status")
    .eq("id", id)
    .single();
  if (r.error || !r.data || r.data.status !== "pending")
    throw new Error("Chỉ bổ sung bằng chứng khi biên bản chờ duyệt.");
  const path = `${r.data.store_id}/violations/${id}/${crypto.randomUUID()}.${f.type === "image/jpeg" ? "jpg" : f.type === "image/png" ? "png" : "webp"}`;
  const u = await supabase.storage
    .from("brewsip-violations")
    .upload(path, f, { contentType: f.type, upsert: false });
  fail(u.error, "Không tải được ảnh. Kiểm tra quyền Storage.");
  const a = await supabase.rpc("brewsip_attach_violation_evidence", { _record: id, _path: path });
  fail(
    a.error,
    "Ảnh đã tải nhưng chưa gắn vào biên bản; cần kiểm tra tệp chưa sử dụng trên Staging.",
  );
  return { path };
}
export async function openEvidence(id: string) {
  const { supabase } = await caller();
  const r = await supabase.from("violation_evidence").select("path").eq("id", id).single();
  if (r.error || !r.data) throw new Error("Không có quyền xem ảnh.");
  const s = await supabase.storage.from("brewsip-violations").createSignedUrl(r.data.path, 60);
  if (s.error || !s.data) throw new Error("Không mở được ảnh.");
  return { url: s.data.signedUrl };
}
export async function readRuleHistory(input: { id: string; page: number }) {
  const { supabase } = await caller();
  const page = Math.min(10000, input.page);
  const r = await supabase
    .from("violation_rule_versions")
    .select("id,actor_id,snapshot,created_at", { count: "exact" })
    .eq("rule_id", input.id)
    .order("created_at", { ascending: false })
    .range((page - 1) * 20, page * 20 - 1);
  fail(r.error, "Không tải được lịch sử quy tắc.");
  return {
    versions: (r.data ?? []) as {
      id: string;
      actor_id: string;
      snapshot: Rule;
      created_at: string;
    }[],
    count: r.count ?? 0,
  };
}
export async function readPerformanceEmployees(store?: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_performance_colleagues", { _store: store ?? null });
  fail(r.error, "Không tải được tên nhân viên.");
  if ((r.data ?? []).length > 500) throw new Error("Chọn cửa hàng để thu hẹp danh sách nhân viên.");
  return (r.data ?? []) as { id: string; full_name: string; store_id: string; own: boolean }[];
}
