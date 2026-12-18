import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
const load = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({ useServerFn: () => load }));
vi.mock("@tanstack/react-router", () => ({ Link: () => null }));
vi.mock("@/lib/multistore.functions", () => ({ getStoreLinks: {}, saveStoreLink: {} }));
vi.mock("@/components/AuthProvider", () => ({
  useAuth: () => ({
    access: {
      userId: "a",
      owner: true,
      stores: [
        { id: "tp", store_name: "Thái Phiên", is_active: true },
        { id: "cl", store_name: "Cát Linh", is_active: true },
      ],
    },
  }),
}));
import { StoreLinksSection } from "@/components/StoreLinksSection";
import { storeLinkInput } from "@/lib/multistore";

const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <StoreLinksSection employeeId="e" homeStoreId="tp" />
    </QueryClientProvider>,
  );

describe("Làm thêm ở cửa hàng khác", () => {
  it("shows the extra store with its own position and pay", async () => {
    load.mockResolvedValue({
      can_add: true,
      links: [
        {
          store_id: "cl",
          store_name: "Cát Linh",
          position: "Quản lý cửa hàng",
          is_active: true,
          note: null,
          pay_visible: true,
          base_salary: 500000,
          hourly_rate: 0,
          can_edit: true,
          updated_by_name: null,
          updated_at: "2026-12-18T00:00:00Z",
        },
      ],
    });
    show();
    expect(await screen.findByText("Cát Linh · Quản lý cửa hàng")).toBeInTheDocument();
    expect(screen.getByText(/Lương ở cửa hàng này: 500\.000/)).toBeInTheDocument();
    // Both stores are used, so nothing left to add.
    expect(screen.queryByRole("button", { name: "Thêm cửa hàng làm thêm" })).toBeNull();
  });
  it("hides the section for people who can neither see nor add extra stores", async () => {
    load.mockResolvedValue({ can_add: false, links: [] });
    const { container } = show();
    await new Promise((r) => setTimeout(r, 20));
    expect(container).toBeEmptyDOMElement();
  });
  it("rejects negative pay", () => {
    expect(
      storeLinkInput.safeParse({
        employee_id: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f40",
        store_id: "3f1f1c2e-6f55-4a57-9a3e-0c1c1d2e3f41",
        position: "Barista",
        base_salary: -1,
        hourly_rate: 0,
        is_active: true,
        note: "",
      }).success,
    ).toBe(false);
  });
});
