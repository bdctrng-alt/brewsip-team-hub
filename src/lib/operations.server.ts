import { z } from "zod";
import { v1Caller } from "./v1.server";
import { contractOf } from "./contract.server";
import { can } from "./access";
import {
  fileExtension,
  type MaterialInput,
  type TemplateInput,
  type Material,
  type Completion,
  type Category,
  type Template,
  type Quiz,
  type QuizDraft,
  type QuizResult,
  type MaterialReaders,
} from "./operations";
async function caller() {
  const ctx = await v1Caller();
  const probe = await contractOf(ctx, "brewsip_operations_contract");
  if (probe.error || probe.data !== 2)
    throw new Error(
      "Đào tạo và Checklist đang khóa: cơ sở dữ liệu chưa có bộ SQL và Storage đã nghiệm thu.",
    );
  return ctx;
}
function failure(
  error: { code?: string; message?: string } | null,
  message = "Không lưu được dữ liệu. Kiểm tra quyền, phiên bản và các hạng mục bắt buộc.",
) {
  if (error)
    throw new Error(
      error.code === "23505"
        ? "Bản ghi đã tồn tại; vui lòng tải lại."
        : // Rules raised by the database carry a Vietnamese message for the user.
          (error.code === "P0001" || error.code === "42501") && /[À-ỹ]/.test(error.message ?? "")
          ? error.message!
          : message,
    );
}
export async function readTraining(input: {
  store?: string | undefined;
  q?: string | undefined;
  status?: string | undefined;
  category?: string | undefined;
  page?: number | undefined;
}) {
  const { supabase, access } = await caller();
  const page = Math.min(10000, input.page ?? 1);
  let query = supabase
    .from("training_materials")
    .select("*", { count: "exact" })
    .order("sort_order")
    .order("id")
    .range((page - 1) * 20, page * 20 - 1);
  if (input.store) {
    // Materials shared to this store (admin draft 06); RLS still decides what is readable.
    const linked = await supabase
      .from("training_material_stores")
      .select("material_id")
      .eq("store_id", input.store)
      .limit(500);
    const ids = linked.error ? [] : (linked.data ?? []).map((l) => l.material_id as string);
    query = ids.length
      ? query.or(`store_id.eq.${input.store},id.in.(${ids.join(",")})`)
      : query.eq("store_id", input.store);
  }
  if (input.q) query = query.ilike("title", `%${input.q.replace(/[%_]/g, "")}%`);
  // Deleting a material switches it off: it leaves the list and shows only under "Ngừng dùng / đã xóa".
  query = input.status ? query.eq("status", input.status) : query.neq("status", "archived");
  if (input.category) query = query.eq("category_id", input.category);
  let categories = supabase
    .from("training_categories")
    .select("id,store_id,name,is_archived")
    .order("name");
  if (input.store) categories = categories.eq("store_id", input.store);
  let history = supabase
    .from("training_completions")
    .select("id,material_id,material_revision,completed_at,material_snapshot,user_id")
    .eq("user_id", access.userId)
    .order("completed_at", { ascending: false })
    .limit(100);
  if (input.store) history = history.eq("store_id", input.store);
  const [m, c, h] = await Promise.all([query, categories, history]);
  [m, c, h].forEach((r) => failure(r.error, "Không tải được thư viện đào tạo."));
  const ids = (m.data ?? []).map((r) => r.id);
  const done = ids.length
    ? await supabase
        .from("training_completions")
        .select("id,material_id,material_revision,completed_at,material_snapshot,user_id")
        .eq("user_id", access.userId)
        .in("material_id", ids)
    : { data: [], error: null };
  failure(done.error);
  return {
    materials: (m.data ?? []) as Material[],
    categories: (c.data ?? []) as Category[],
    history: (h.data ?? []) as Completion[],
    completions: (done.data ?? []) as Completion[],
    count: m.count ?? 0,
  };
}
export async function writeMaterial(input: MaterialInput) {
  const { supabase, access } = await caller();
  if (!can(access, "content.manage", input.store_id))
    throw new Error("Không có quyền quản lý tài liệu tại cửa hàng này.");
  if (input.status === "published" && !can(access, "content.approve", input.store_id)) {
    // Managers may keep an already published material published (e.g. reorder) — the database
    // refuses any content change without approval.
    const current = input.id
      ? await supabase.from("training_materials").select("status").eq("id", input.id).single()
      : null;
    if (current?.data?.status !== "published")
      throw new Error('Tài liệu cần Owner hoặc người được ủy quyền duyệt. Hãy chọn "Gửi duyệt".');
  }
  const { id, expected_revision, ...fields } = input;
  const q = id
    ? supabase
        .from("training_materials")
        .update(fields)
        .eq("id", id)
        .eq("store_id", input.store_id)
        .eq("revision", expected_revision ?? 0)
    : supabase.from("training_materials").insert(fields);
  const r = await q.select("*").single();
  failure(r.error, "Không lưu được tài liệu; có thể phiên bản đã thay đổi. Tải lại trước khi sửa.");
  return r.data as Material;
}
/** N2: Owner or delegated Operating Partner returns a material with a reason (never their own). */
export async function decideMaterial(input: {
  id: string;
  action: "reject" | "request_changes";
  note: string;
}) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_training_decide", {
    _id: input.id,
    _action: input.action,
    _note: input.note,
  });
  if (r.error) {
    const own = r.error.message && /[À-ỹ]/.test(r.error.message) ? r.error.message : "";
    throw new Error(own || "Không lưu được quyết định.");
  }
  return { ok: true };
}
export async function writeCategory(input: {
  id?: string | undefined;
  store_id: string;
  name: string;
  is_archived: boolean;
}) {
  const { supabase, access } = await caller();
  if (!can(access, "content.manage", input.store_id))
    throw new Error("Không có quyền quản lý danh mục.");
  const { id, ...fields } = input;
  const r = await (
    id
      ? supabase
          .from("training_categories")
          .update(fields)
          .eq("id", id)
          .eq("store_id", input.store_id)
      : supabase.from("training_categories").insert(fields)
  )
    .select("id")
    .single();
  failure(r.error);
  if (!r.data) throw new Error("Không tìm thấy bản ghi hoặc không có quyền truy cập.");
  return { id: r.data.id as string };
}
export async function acknowledge(input: { id: string; revision: number }) {
  const { supabase, access } = await caller();
  const m = await supabase
    .from("training_materials")
    .select("*")
    .eq("id", input.id)
    .eq("status", "published")
    .eq("revision", input.revision)
    .single();
  failure(m.error, "Tài liệu đã đổi phiên bản hoặc không còn được phân công. Tải lại thư viện.");
  if (!m.data) throw new Error("Tài liệu không còn khả dụng.");
  const r = await supabase.from("training_completions").insert({
    material_id: input.id,
    store_id: m.data.store_id,
    user_id: access.userId,
    material_revision: input.revision,
    material_snapshot: {},
  });
  failure(r.error);
  return { saved: true };
}
export async function readChecklists(input: {
  store?: string | undefined;
  kind?: string | undefined;
  q?: string | undefined;
  page?: number | undefined;
}) {
  const { supabase } = await caller();
  const page = Math.min(10000, input.page ?? 1);
  let t = supabase
    .from("checklist_templates")
    .select("*", { count: "exact" })
    .is("deleted_at", null)
    .order("is_active", { ascending: false })
    .order("updated_at", { ascending: false })
    .order("id")
    .range((page - 1) * 20, page * 20 - 1);
  if (input.store) t = t.eq("store_id", input.store);
  if (input.kind) t = t.eq("kind", input.kind);
  if (input.q) t = t.ilike("name", `%${input.q.replace(/[%_]/g, "")}%`);
  const templates = await t;
  failure(templates.error, "Không tải được mẫu checklist.");
  return {
    templates: (templates.data ?? []) as Template[],
    templateCount: templates.count ?? 0,
  };
}
export async function writeTemplate(input: TemplateInput) {
  const { supabase, access } = await caller();
  if (!can(access, "content.manage", input.store_id))
    throw new Error("Không có quyền quản lý mẫu checklist.");
  const { id, expected_version, ...fields } = input;
  const r = await (
    id
      ? supabase
          .from("checklist_templates")
          .update(fields)
          .eq("id", id)
          .eq("store_id", input.store_id)
          .eq("version", expected_version ?? 0)
      : supabase.from("checklist_templates").insert(fields)
  )
    .select("*")
    .single();
  failure(
    r.error,
    "Không lưu được mẫu. Không được xóa hạng mục đã dùng; tải lại nếu phiên bản đã đổi.",
  );
  return r.data as Template;
}
/** SQL 102: only leaves the list. The row and every past day stay; one in use must be switched off first. */
export async function removeTemplate(input: { id: string; store_id: string }) {
  const { supabase, access } = await caller();
  if (!can(access, "content.manage", input.store_id))
    throw new Error("Không có quyền quản lý mẫu checklist.");
  const r = await supabase
    .from("checklist_templates")
    .update({ deleted_at: new Date().toISOString() })
    .eq("id", input.id)
    .eq("store_id", input.store_id)
    .eq("is_active", false)
    .is("deleted_at", null)
    .select("id")
    .maybeSingle();
  failure(r.error, "Không xóa được mẫu.");
  if (!r.data) throw new Error("Mẫu này đang dùng hoặc đã xóa rồi. Tải lại trang rồi thử lại.");
  return { id: r.data.id as string };
}
export async function startRun(input: { template_id: string; run_date: string; shift: string }) {
  const { supabase, access } = await caller();
  const t = await supabase
    .from("checklist_templates")
    .select("*")
    .eq("id", input.template_id)
    .eq("is_active", true)
    .single();
  failure(t.error);
  if (!t.data) throw new Error("Không tìm thấy bản ghi hoặc không có quyền truy cập.");
  if (!can(access, "checklist.perform", t.data.store_id))
    throw new Error("Không có quyền tham gia checklist tại cửa hàng này.");
  const key = {
    store_id: t.data.store_id,
    run_date: input.run_date,
    shift: input.shift,
    kind: t.data.kind,
  };
  const old = await supabase.from("checklist_shift_runs").select("id").match(key).maybeSingle();
  failure(old.error);
  if (old.data) return { id: old.data.id as string };
  const r = await supabase
    .from("checklist_shift_runs")
    .insert({
      ...key,
      template_id: input.template_id,
      template_snapshot: {},
      created_by: access.userId,
    })
    .select("id")
    .single();
  if (r.error?.code === "23505") {
    const existing = await supabase.from("checklist_shift_runs").select("id").match(key).single();
    failure(existing.error);
    if (!existing.data) throw new Error("Không tìm thấy bản ghi hoặc không có quyền truy cập.");
    return { id: existing.data.id as string };
  }
  failure(r.error);
  if (!r.data) throw new Error("Không tìm thấy bản ghi hoặc không có quyền truy cập.");
  return { id: r.data.id as string };
}
/** Opens every active shift checklist of a store for one day, so anyone can do later shifts' tasks early. */
export async function startDayRuns(input: { store_id: string; run_date: string }) {
  const { supabase, access } = await caller();
  if (!can(access, "checklist.perform", input.store_id))
    throw new Error("Không có quyền tham gia checklist tại cửa hàng này.");
  const t = await supabase
    .from("checklist_templates")
    .select("id,name")
    .eq("store_id", input.store_id)
    .eq("kind", "shift")
    .eq("is_active", true)
    .order("name");
  failure(t.error);
  const templates = (t.data ?? []) as { id: string; name: string }[];
  if (!templates.length)
    throw new Error("Cửa hàng chưa có mẫu checklist loại “Ca làm việc” đang áp dụng.");
  const ids: string[] = [];
  for (const template of templates) {
    const run = await startRun({
      template_id: template.id,
      run_date: input.run_date,
      shift: template.name.trim().slice(0, 80),
    });
    ids.push(run.id);
  }
  return { count: ids.length };
}
export async function uploadFile(data: FormData) {
  const { supabase, access } = await caller();
  const kind = data.get("kind") as "materials" | "runs" | "initiative" | "bills";
  const id = String(data.get("id"));
  const file = data.get("file");
  if (!(file instanceof File) || file.size === 0 || file.size > 50 * 1024 * 1024)
    throw new Error("Chọn tệp có dung lượng tối đa 50 MB.");
  const ext = fileExtension(file.type);
  if (!ext || (kind !== "materials" && !file.type.startsWith("image/")))
    throw new Error("Chỉ nhận PDF, JPG, PNG, WebP, MP4 hoặc WebM; bằng chứng chỉ nhận ảnh.");
  if (kind === "initiative") {
    // No record yet: the photo waits under the id the points will be saved with (SQL 61). Quản lý and above only.
    const store = String(data.get("store"));
    if (!can(access, "employees.read", store))
      throw new Error("Không có quyền tải ảnh ở cửa hàng này.");
    const path = `${store}/initiative/${id}/${crypto.randomUUID()}.${ext}`;
    const saved = await supabase.storage
      .from("brewsip-checklists")
      .upload(path, file, { contentType: file.type, upsert: false });
    failure(saved.error, "Không tải được ảnh. Thử lại.");
    return { path };
  }
  if (kind === "bills") {
    // Waits under the id the bill will be saved with (SQL 66); the Storage rule checks the store.
    const path = `${z.uuid().parse(data.get("store"))}/bills/${id}/${crypto.randomUUID()}.${ext}`;
    const saved = await supabase.storage
      .from("brewsip-checklists")
      .upload(path, file, { contentType: file.type, upsert: false });
    failure(saved.error, "Không tải được ảnh bill. Thử lại.");
    return { path };
  }
  const r = await supabase
    .from(kind === "materials" ? "training_materials" : "checklist_shift_runs")
    .select("store_id,status")
    .eq("id", id)
    .single();
  failure(r.error);
  if (!r.data) throw new Error("Không tìm thấy bản ghi hoặc không có quyền truy cập.");
  // A closed list may still hold tasks taken over by the next shift; the Storage rule decides (SQL 61).
  if (!can(access, kind === "materials" ? "content.manage" : "checklist.perform", r.data.store_id))
    throw new Error("Không có quyền tải tệp cho bản ghi này.");
  const path = `${r.data.store_id}/${kind}/${id}/${crypto.randomUUID()}.${ext}`;
  const upload = await supabase.storage
    .from(kind === "materials" ? "brewsip-training" : "brewsip-checklists")
    .upload(path, file, { contentType: file.type, upsert: false });
  failure(upload.error, "Không tải được tệp. Kiểm tra bucket private và quyền truy cập.");
  return { path };
}
export async function signedFile(path: string) {
  const { supabase } = await caller();
  const bucket = path.split("/")[1] === "materials" ? "brewsip-training" : "brewsip-checklists";
  const r = await supabase.storage.from(bucket).createSignedUrl(path, 60);
  failure(r.error, "Không có quyền xem tệp hoặc tệp không còn tồn tại.");
  return { url: r.data!.signedUrl };
}
export async function readProgress(store?: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_operational_progress", { _store: store ?? null });
  failure(r.error, "Không tải được tiến độ đào tạo và checklist.");
  return r.data as { assigned: number; learned: number; today_runs: number; today_done: number };
}
/** SQL 108: the questions, without the right answers. */
export async function readQuiz(id: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_training_quiz", { _material: id });
  failure(r.error, "Không tải được câu hỏi của tài liệu.");
  return r.data as Quiz;
}
export async function readQuizToEdit(id: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_training_quiz", { _material: id, _edit: true });
  failure(r.error, "Không tải được câu hỏi của tài liệu.");
  return r.data as { questions: QuizDraft[]; can_edit: boolean };
}
export async function writeQuiz(input: { id: string; questions: QuizDraft[] }) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_training_quiz_save", {
    _material: input.id,
    _questions: input.questions,
  });
  failure(r.error, "Không lưu được câu hỏi.");
  return { saved: true };
}
export async function sendAnswers(input: { id: string; revision: number; answers: number[] }) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_training_answer", {
    _material: input.id,
    _revision: input.revision,
    _answers: input.answers,
  });
  failure(r.error, "Không gửi được câu trả lời. Thử lại.");
  return r.data as QuizResult;
}
export async function readReaders(store?: string) {
  const { supabase } = await caller();
  const r = await supabase.rpc("brewsip_training_readers", { _store: store ?? null });
  failure(r.error, "Không tải được danh sách người đã học.");
  return r.data as ({ material_id: string } & MaterialReaders)[];
}
