import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
const save = vi.hoisted(() => vi.fn());
const who = vi.hoisted(() => ({ access: null as unknown }));
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<object>()),
  useServerFn: () => save,
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => who }));
import { MaterialForm } from "@/components/TrainingForms";
import type { Material } from "@/lib/operations";

const tp = "67b75b42-99e8-40f2-91f2-22dca56a7e19",
  cl = "7eb9b03f-9faa-44b3-ad41-de6d5eb3d640";
const stores = [
  { id: tp, store_name: "Thái Phiên", is_active: true },
  { id: cl, store_name: "Cát Linh", is_active: true },
];
const lesson = {
  id: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40",
  store_id: tp,
  category_id: null,
  title: "Quy định",
  description: "",
  body: "x",
  video_url: "",
  status: "published",
  target_roles: ["staff"],
  attachment_paths: [],
  sort_order: 0,
  revision: 2,
  created_by: tp,
  updated_at: "2026-12-31T00:00:00Z",
  use: { stores: [{ id: tp, name: "Thái Phiên" }], learn: false, can_edit: true },
} as Material;
function open(owner: boolean) {
  who.access = {
    active: true,
    owner,
    userId: "u",
    stores,
    storeRoles: owner ? [] : [{ store_id: tp, role: "manager" }],
  };
  save.mockResolvedValue({ ...lesson, questions: [], can_edit: true });
  render(
    <QueryClientProvider client={new QueryClient()}>
      <MaterialForm material={lesson} storeId={tp} categories={[]} onClose={() => {}} />
    </QueryClientProvider>,
  );
}
const sent = () => save.mock.calls.map((c) => c[0]?.data).find((d) => d?.title);
beforeEach(() => save.mockReset());

describe("which stores use a training material", () => {
  it("the Owner ticks the other store and both are saved", async () => {
    open(true);
    expect((screen.getByLabelText("Thái Phiên") as HTMLInputElement).checked).toBe(true);
    fireEvent.click(screen.getByLabelText("Cát Linh"));
    fireEvent.click(screen.getByRole("button", { name: "Lưu tài liệu" }));
    await waitFor(() => expect(sent()?.stores).toEqual([tp, cl]));
  });
  it("asks for at least one store", () => {
    open(true);
    fireEvent.click(screen.getByLabelText("Thái Phiên"));
    fireEvent.click(screen.getByRole("button", { name: "Lưu tài liệu" }));
    expect(screen.getByText("Chọn ít nhất một cửa hàng dùng bài này.")).toBeTruthy();
    expect(sent()).toBeUndefined();
  });
  it("a Manager has no ticks and sends none", async () => {
    open(false);
    expect(screen.queryByText("Cửa hàng nào dùng bài này?")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Lưu tài liệu" }));
    await waitFor(() => expect(sent()).toBeTruthy());
    expect(sent()).not.toHaveProperty("stores");
  });
});
