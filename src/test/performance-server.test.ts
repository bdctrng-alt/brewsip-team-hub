import { beforeEach, describe, it, expect, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import {
  writeRule,
  reportViolation,
  decide,
  explain,
  readPerformance,
  writeReview,
  uploadEvidence,
  openEvidence,
} from "@/lib/performance.server";
const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
type Mock = ReturnType<typeof vi.fn>;
let chain: Record<string, Mock>;
let responses: unknown[];
let client: { rpc: Mock; from: Mock; storage: { from: Mock } };
const rule = {
  store_id: store,
  violation_code: "V01",
  violation_name: "Test",
  category: "Test",
  severity: "V1" as const,
  point_deduction: 3,
  description: "",
  active: true,
};
beforeEach(() => {
  responses = [];
  chain = {};
  for (const method of [
    "select",
    "eq",
    "insert",
    "update",
    "order",
    "range",
    "gte",
    "lte",
    "or",
    "limit",
  ])
    chain[method] = vi.fn(() => chain);
  chain["single"] = vi.fn(async () => responses.shift());
  chain["then"] = vi.fn((resolve: (v: unknown) => unknown) =>
    Promise.resolve(responses.shift()).then(resolve),
  );
  client = {
    rpc: vi.fn(async () => ({ data: 3, error: null })),
    from: vi.fn(() => chain),
    storage: {
      from: vi.fn(() => ({
        upload: vi.fn(async () => ({ data: {}, error: null })),
        createSignedUrl: vi.fn(async () => ({
          data: { signedUrl: "https://example.test/signed" },
          error: null,
        })),
      })),
    },
  };
  caller.mockResolvedValue({
    supabase: client,
    access: {
      userId: id,
      active: true,
      owner: false,
      stores: [{ id: store, is_active: true, store_name: "Test" }],
      storeRoles: [{ store_id: store, role: "manager", can_view_compensation: false }],
    },
  });
});
describe("performance server paths (synthetic client, not live database)", () => {
  it("missing capability stops all table requests", async () => {
    client.rpc.mockResolvedValue({ data: 2, error: null });
    await expect(writeRule(rule)).rejects.toThrow("đang khóa");
    expect(client.from).not.toHaveBeenCalled();
  });
  it("rule create never sets actor or history on client input", async () => {
    responses.push({ data: { id }, error: null });
    await writeRule(rule);
    expect(chain["insert"]).toHaveBeenCalledWith({ ...rule, violation_code: "" });
  });
  it("rule edit uses expected timestamp", async () => {
    responses.push({ data: { store_id: store }, error: null }, { data: { id }, error: null });
    await writeRule({ ...rule, id, expected_updated_at: "stamp" });
    expect(chain["eq"]).toHaveBeenCalledWith("updated_at", "stamp");
    expect(chain["update"]?.mock.calls[0]?.[0]).not.toHaveProperty("expected_updated_at");
    expect(chain["update"]?.mock.calls[0]?.[0]).not.toHaveProperty("violation_code");
  });
  it("manager cannot edit global or another store rule", async () => {
    responses.push({ data: { store_id: null }, error: null });
    await expect(writeRule({ ...rule, id, expected_updated_at: "stamp" })).rejects.toThrow(
      "phạm vi",
    );
    expect(chain["update"]).not.toHaveBeenCalled();
  });
  it("report rejects employee outside store before insert", async () => {
    client.rpc
      .mockResolvedValueOnce({ data: 3, error: null })
      .mockResolvedValueOnce({ data: [{ id, store_id: "other" }], error: null });
    await expect(
      reportViolation({
        store_id: store,
        employee_id: id,
        violation_rule_id: id,
        incident_date: "2026-12-10",
        description: "Test",
      }),
    ).rejects.toThrow("không thuộc");
    expect(chain["insert"]).not.toHaveBeenCalled();
  });
  it("report sends facts only, database supplies snapshot/status/actor", async () => {
    client.rpc
      .mockResolvedValueOnce({ data: 3, error: null })
      .mockResolvedValueOnce({ data: [{ id, store_id: store }], error: null });
    responses.push({ data: { id }, error: null });
    await reportViolation({
      store_id: store,
      employee_id: id,
      violation_rule_id: id,
      incident_date: "2026-12-10",
      description: "Test",
    });
    expect(chain["insert"]?.mock.calls[0]?.[0]).not.toHaveProperty("rule_snapshot");
  });
  it.each(["approved", "rejected"])("processed %s record cannot be changed", async (status) => {
    responses.push({ data: { store_id: store, status }, error: null });
    await expect(
      decide({ id, status: "approved", reason: "Review", expected_updated_at: "stamp" }),
    ).rejects.toThrow("đã xử lý");
    expect(chain["update"]).not.toHaveBeenCalled();
  });
  it("approval uses pending and expected version predicates", async () => {
    responses.push(
      { data: { store_id: store, status: "pending" }, error: null },
      { data: { id }, error: null },
    );
    await decide({ id, status: "approved", reason: "Review", expected_updated_at: "stamp" });
    expect(chain["update"]).toHaveBeenCalledWith({ status: "approved", decision_reason: "Review" });
    expect(chain["eq"]).toHaveBeenCalledWith("status", "pending");
    expect(chain["eq"]).toHaveBeenCalledWith("updated_at", "stamp");
  });
  it("explanation uses caller-scoped RPC, never supplied actor", async () => {
    await explain({ id, text: "Giải trình", expected_updated_at: "stamp" });
    expect(client.rpc).toHaveBeenCalledWith("brewsip_explain_violation", {
      _record: id,
      _text: "Giải trình",
      _expected_updated_at: "stamp",
    });
  });
  it("KPI filters passed to authorized aggregation, no table export", async () => {
    await readPerformance({ store, employee: id, from: "2026-12-01", to: "2026-12-10", page: 1 });
    expect(client.rpc).toHaveBeenCalledWith("brewsip_performance", {
      _store: store,
      _employee: id,
      _from: "2026-12-01",
      _to: "2026-12-10",
      _page: 1,
    });
    expect(client.from).not.toHaveBeenCalled();
  });
  it("review correction preserves supersedes and reason, never client metrics", async () => {
    await writeReview({
      employee_id: id,
      month: "2026-12",
      note: "Review",
      supersedes: id,
      correction_reason: "Correct",
    });
    expect(client.rpc).toHaveBeenCalledWith("brewsip_save_review", {
      _employee: id,
      _month: "2026-12",
      _note: "Review",
      _supersedes: id,
      _reason: "Correct",
    });
  });
  it("HTML evidence rejected before Storage", async () => {
    const d = new FormData();
    d.set("id", id);
    d.set("file", new File(["html"], "x.html", { type: "text/html" }));
    await expect(uploadEvidence(d)).rejects.toThrow("Chỉ nhận ảnh");
    expect(client.storage.from).not.toHaveBeenCalled();
  });
  it("signed evidence expires in 60 seconds and requires visible attachment", async () => {
    responses.push({ data: { path: `${store}/violations/${id}/${id}.jpg` }, error: null });
    expect((await openEvidence(id)).url).toContain("signed");
    expect(client.storage.from).toHaveBeenCalledWith("brewsip-violations");
    expect(client.storage.from.mock.results[0]?.value.createSignedUrl).toHaveBeenCalledWith(
      `${store}/violations/${id}/${id}.jpg`,
      60,
    );
  });
  it("stale explanation error is reported instead of claiming success", async () => {
    client.rpc
      .mockResolvedValueOnce({ data: 3, error: null })
      .mockResolvedValueOnce({ data: null, error: { code: "P0001" } });
    await expect(explain({ id, text: "Older tab", expected_updated_at: "old" })).rejects.toThrow(
      "phiên bản mới nhất",
    );
  });
  it("other-store approval is blocked before writes", async () => {
    responses.push({ data: { store_id: "other", status: "pending" }, error: null });
    await expect(
      decide({ id, status: "approved", reason: "Review", expected_updated_at: "stamp" }),
    ).rejects.toThrow("quyền phê duyệt");
    expect(chain["update"]).not.toHaveBeenCalled();
  });
  it("pending report can be rejected with explicit reason", async () => {
    responses.push(
      { data: { store_id: store, status: "pending" }, error: null },
      { data: { id }, error: null },
    );
    await decide({
      id,
      status: "rejected",
      reason: "Insufficient evidence",
      expected_updated_at: "stamp",
    });
    expect(chain["update"]).toHaveBeenCalledWith({
      status: "rejected",
      decision_reason: "Insufficient evidence",
    });
  });
});
