import { beforeEach, describe, expect, it, vi } from "vitest";
const caller = vi.hoisted(() => vi.fn());
vi.mock("@/lib/v1.server", () => ({ v1Caller: caller }));
import {
  addSharedTasks,
  writeTaskBoard,
  startRun,
  writeMaterial,
  writeTemplate,
  uploadFile,
  signedFile,
} from "@/lib/operations.server";
const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
let responses: unknown[];
type Mock = ReturnType<typeof vi.fn>;
type Chain = Record<string, Mock>;
let chain: Chain;
let client: { rpc: Mock; from: Mock; storage: { from: Mock } };
beforeEach(() => {
  responses = [];
  chain = {};
  for (const method of [
    "select",
    "eq",
    "match",
    "insert",
    "update",
    "upsert",
    "order",
    "range",
    "is",
  ]) {
    chain[method] = vi.fn(() => chain);
  }
  chain["single"] = vi.fn(async () => responses.shift());
  chain["maybeSingle"] = vi.fn(async () => responses.shift());
  chain["then"] = vi.fn((resolve: (value: unknown) => unknown) =>
    Promise.resolve(responses.shift()).then(resolve),
  );
  client = {
    rpc: vi.fn(async () => ({ data: 2, error: null })),
    from: vi.fn(() => chain),
    storage: {
      from: vi.fn(() => ({
        upload: vi.fn(async () => ({ data: {}, error: null })),
        createSignedUrl: vi.fn(async () => ({
          data: { signedUrl: "https://staging.example.test/signed" },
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
describe("Operations server paths (isolated synthetic client, not live CRUD)", () => {
  it("missing operations contract blocks all table requests", async () => {
    client.rpc.mockResolvedValue({ data: 1, error: null });
    await expect(
      startRun({ template_id: id, run_date: "2026-12-10", shift: "Ca 1" }),
    ).rejects.toThrow("đang khóa");
    expect(client.from).not.toHaveBeenCalled();
  });
  it("same store/date/shift/kind returns existing common run, not per-user copy", async () => {
    responses.push(
      { data: { store_id: store, kind: "opening" }, error: null },
      { data: { id }, error: null },
    );
    expect(await startRun({ template_id: id, run_date: "2026-12-10", shift: "Ca 1" })).toEqual({
      id,
    });
    expect(chain["insert"]!).not.toHaveBeenCalled();
    expect(chain["match"]!).toHaveBeenCalledWith({
      store_id: store,
      run_date: "2026-12-10",
      shift: "Ca 1",
      kind: "opening",
    });
  });
  it("racing insert conflict joins the winning shared run", async () => {
    responses.push(
      { data: { store_id: store, kind: "opening" }, error: null },
      { data: null, error: null },
      { data: null, error: { code: "23505" } },
      { data: { id }, error: null },
    );
    expect(await startRun({ template_id: id, run_date: "2026-12-10", shift: "Ca 1" })).toEqual({
      id,
    });
  });
  it("template update uses expected version and never writes supplied version counter", async () => {
    responses.push({ data: { id }, error: null });
    await writeTemplate({
      id,
      expected_version: 3,
      store_id: store,
      name: "Mở ca",
      kind: "opening",
      is_active: true,
      items: [{ id, label: "Quầy", required: true, evidence_required: false }],
    });
    expect(chain["eq"]!).toHaveBeenCalledWith("version", 3);
    expect(chain["update"]!.mock.calls[0]?.[0]).not.toHaveProperty("version");
  });
  it("a shared task goes only to the shift without it, guarded by the version just read", async () => {
    const item = { id, label: "Bật nhạc", required: true, evidence_required: false };
    const list = (slot: string, label: string) => ({
      ...{ id: slot, slot, name: slot, kind: "shift", is_active: true, version: 7 },
      items: [{ ...item, label }],
    });
    responses.push(
      { data: [list("morning", "bật nhạc"), list("evening", "Tắt đèn")], error: null },
      { data: { id: "evening" }, error: null },
    );
    const adds = (["morning", "evening"] as const).map((slot) => ({ slot, item }));
    await addSharedTasks({ store_id: store, adds });
    expect(chain["update"]!).toHaveBeenCalledTimes(1);
    expect(chain["update"]!.mock.calls[0]![0].items).toMatchObject([
      { label: "Tắt đèn" },
      { label: "Bật nhạc" },
    ]);
    expect(chain["eq"]!).toHaveBeenCalledWith("id", "evening");
    expect(chain["eq"]!).toHaveBeenCalledWith("version", 7);
    responses.push(
      { data: [list("evening", "Tắt đèn")], error: null },
      { data: null, error: null },
    );
    await expect(addSharedTasks({ store_id: store, adds: adds.slice(1) })).rejects.toThrow(
      "vừa có người sửa",
    );
  });
  it("the task board writes nothing when one of its lists is out of date", async () => {
    const items = [{ id, label: "Quầy", required: true, evidence_required: false }];
    const templates = [
      { id: "a", version: 2, items },
      { id: "b", version: 5, items },
    ];
    responses.push({
      data: [
        { id: "a", version: 2 },
        { id: "b", version: 6 },
      ],
      error: null,
    });
    await expect(writeTaskBoard({ store_id: store, templates })).rejects.toThrow("ở chỗ khác");
    expect(chain["update"]!).not.toHaveBeenCalled();
    responses.push(
      { data: templates, error: null },
      { data: { id: "a" }, error: null },
      { data: { id: "b" }, error: null },
    );
    await writeTaskBoard({ store_id: store, templates });
    expect(chain["update"]!.mock.calls).toEqual([[{ items }], [{ items }]]);
    expect(chain["eq"]!).toHaveBeenCalledWith("version", 5);
  });
  it("training update protects expected revision", async () => {
    responses.push({ data: { id }, error: null });
    await writeMaterial({
      id,
      expected_revision: 2,
      store_id: store,
      category_id: null,
      title: "Test",
      description: "",
      body: "",
      video_url: "",
      status: "review",
      target_roles: ["staff"],
      attachment_paths: [],
      sort_order: 0,
    });
    expect(chain["eq"]!).toHaveBeenCalledWith("revision", 2);
  });
  it("a Manager cannot publish a new material without approval", async () => {
    await expect(
      writeMaterial({
        store_id: store,
        category_id: null,
        title: "Test",
        description: "",
        body: "",
        video_url: "",
        status: "published",
        target_roles: ["staff"],
        attachment_paths: [],
        sort_order: 0,
      }),
    ).rejects.toThrow(/Gửi duyệt/);
  });
  it("HTML files never reach Storage upload", async () => {
    const data = new FormData();
    data.set("kind", "materials");
    data.set("id", id);
    data.set("file", new File(["html"], "x.html", { type: "text/html" }));
    await expect(uploadFile(data)).rejects.toThrow("Chỉ nhận PDF");
    expect(client.storage.from).not.toHaveBeenCalled();
  });
  it("private viewing uses signed URLs with 60-second TTL", async () => {
    const result = await signedFile(`${store}/runs/${id}/${id}.jpg`);
    expect(client.storage.from).toHaveBeenCalledWith("brewsip-checklists");
    expect(result.url).toContain("/signed");
    expect(client.storage.from.mock.results[0]?.value.createSignedUrl).toHaveBeenCalledWith(
      `${store}/runs/${id}/${id}.jpg`,
      60,
    );
  });
});
