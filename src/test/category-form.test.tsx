import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<typeof import("@tanstack/react-start")>()),
  useServerFn: () => vi.fn(),
}));
vi.mock("@/lib/operations.functions", () => ({
  saveMaterial: {},
  saveCategory: {},
  acknowledgeTraining: {},
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: null }) }));
import { CategoryForm } from "@/components/TrainingForms";

const store = "67b75b42-99e8-40f2-91f2-22dca56a7e19";
function open(category: Parameters<typeof CategoryForm>[0]["category"]) {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <CategoryForm category={category} storeId={store} onClose={() => {}} />
    </QueryClientProvider>,
  );
}
describe("training category form", () => {
  it("hides 'Ngừng dùng danh mục này' when adding a category", () => {
    open(null);
    expect(screen.queryByLabelText("Ngừng dùng danh mục này")).toBeNull();
  });
  it("keeps 'Ngừng dùng danh mục này' when editing a category", () => {
    open({
      id: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40",
      store_id: store,
      name: "Pha chế",
      is_archived: false,
    });
    expect(screen.getByLabelText("Ngừng dùng danh mục này")).toBeTruthy();
  });
});
