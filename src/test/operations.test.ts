import { describe, expect, it } from "vitest";
import {
  currentCompletion,
  fileExtension,
  materialInput,
  templateInput,
  pathSchema,
} from "@/lib/operations";
import { can, type Access } from "@/lib/access";
const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19";
const id = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
const item = { id, label: "Vệ sinh quầy", required: true, evidence_required: true };
describe("Training revision acknowledgments", () => {
  it("a previous revision does not complete a new revision", () => {
    expect(
      currentCompletion({ id, revision: 2 }, [{ material_id: id, material_revision: 1 }]),
    ).toBe(false);
  });
  it("current revision is completed independently", () => {
    expect(
      currentCompletion({ id, revision: 2 }, [{ material_id: id, material_revision: 2 }]),
    ).toBe(true);
  });
  it("another material acknowledgment cannot complete this material", () => {
    expect(
      currentCompletion({ id, revision: 1 }, [{ material_id: store, material_revision: 1 }]),
    ).toBe(false);
  });
});
describe("Operational role rules", () => {
  const access = (role: "partner" | "manager" | "shift_leader" | "staff"): Access => ({
    userId: id,
    active: true,
    owner: false,
    stores: [{ id: store, store_name: "Test", is_active: true }],
    storeRoles: [{ store_id: store, role, can_view_compensation: false }],
  });
  it("Manager manages training and checklist templates at the assigned store", () =>
    expect(can(access("manager"), "content.manage", store)).toBe(true));
  it.each(["partner", "shift_leader", "staff"] as const)(
    "%s cannot author templates or training",
    (role) => expect(can(access(role), "content.manage", store)).toBe(false),
  );
  it.each(["manager", "shift_leader", "staff"] as const)(
    "%s contributes to a shared checklist",
    (role) => expect(can(access(role), "checklist.perform", store)).toBe(true),
  );
  it("Partner only reads checklists", () =>
    expect(can(access("partner"), "checklist.perform", store)).toBe(false));
  it("cross-store authoring is denied", () =>
    expect(can(access("manager"), "content.manage", id)).toBe(false));
  it("inactive account cannot perform checklist even with role", () =>
    expect(can({ ...access("staff"), active: false }, "checklist.perform", store)).toBe(false));
});
describe("Upload and authoring validation", () => {
  it("unsupported HTML upload is rejected", () =>
    expect(fileExtension("text/html")).toBeUndefined());
  it("PDF and video uploads have explicit types", () => {
    expect(fileExtension("application/pdf")).toBe("pdf");
    expect(fileExtension("video/mp4")).toBe("mp4");
  });
  it("external/public file URL cannot be submitted as private evidence", () =>
    expect(pathSchema.safeParse("https://example.test/photo.jpg").success).toBe(false));
  it("private file path contains UUID store and record", () =>
    expect(pathSchema.safeParse(`${store}/runs/${id}/${id}.jpg`).success).toBe(true));
  it("duplicate item IDs cannot be saved", () =>
    expect(
      templateInput.safeParse({
        store_id: store,
        name: "Mở ca",
        kind: "opening",
        is_active: true,
        items: [item, item],
      }).success,
    ).toBe(false));
  it("empty templates cannot be saved", () =>
    expect(
      templateInput.safeParse({
        store_id: store,
        name: "Mở ca",
        kind: "opening",
        is_active: true,
        items: [],
      }).success,
    ).toBe(false));
  it("training requires at least one assigned role", () =>
    expect(
      materialInput.safeParse({
        store_id: store,
        category_id: null,
        title: "Test",
        description: "",
        body: "",
        video_url: "",
        status: "draft",
        target_roles: [],
        attachment_paths: [],
        sort_order: 0,
      }).success,
    ).toBe(false));
});
