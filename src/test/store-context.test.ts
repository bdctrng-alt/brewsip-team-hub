import { describe, expect, it, vi } from "vitest";
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: null }) }));
import { resolveStore } from "@/components/StoreContext";
import type { Access } from "@/lib/access";

const stores = [
  { id: "a", store_name: "Thái Phiên", is_active: true },
  { id: "b", store_name: "Cát Linh", is_active: true },
];
const owner = { owner: true, stores } as unknown as Access;
const staff = { owner: false, stores: [stores[1]] } as unknown as Access;

describe("store selection", () => {
  it("starts an Owner on the first store so create buttons are visible", () =>
    expect(resolveStore(owner, "")).toBe("a"));
  it("keeps the Owner's choice of all stores or another store", () => {
    expect(resolveStore(owner, "all")).toBe("all");
    expect(resolveStore(owner, "b")).toBe("b");
  });
  it("never gives staff the all-stores view or a store outside their access", () => {
    expect(resolveStore(staff, "all")).toBe("b");
    expect(resolveStore(staff, "a")).toBe("b");
  });
  it("falls back to all stores for an Owner with no stores", () =>
    expect(resolveStore({ owner: true, stores: [] } as unknown as Access, "")).toBe("all"));
});
