import { render, screen, fireEvent, cleanup } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ path: "/kho" }));
vi.mock("@/components/AuthProvider", () => {
  const tp = { id: "tp", store_name: "Thái Phiên", is_active: true };
  const cl = { id: "cl", store_name: "Cát Linh", is_active: true };
  const access = { userId: "tam", owner: false, active: true, storeRoles: [] };
  const value = { access: { ...access, stores: [tp], stockStores: [cl] } };
  return { useAuth: () => value };
});
vi.mock("@tanstack/react-router", () => ({
  useRouterState: ({ select }: { select: (r: unknown) => unknown }) =>
    select({ location: { pathname: h.path } }),
}));
import { StoreProvider, useStore } from "@/components/StoreContext";

function Probe() {
  const { store, stores, setStore } = useStore();
  return (
    <>
      <p>
        {store} / {stores.map((s) => s.id).join(",")}
      </p>
      <button onClick={() => setStore("cl")}>cl</button>
      <button onClick={() => setStore("tp")}>tp</button>
    </>
  );
}
const show = (path: string) => {
  cleanup();
  h.path = path;
  render(
    <StoreProvider>
      <Probe />
    </StoreProvider>,
  );
};

describe("a store where someone only does the stock", () => {
  beforeEach(() => localStorage.clear());
  it("can be picked on Kho hàng, starts on the own store", () => {
    show("/kho");
    screen.getByText("tp / tp,cl");
    fireEvent.click(screen.getByText("cl"));
    screen.getByText("cl / tp,cl");
  });
  it("is used on no other page, and remembered for Kho hàng", () => {
    show("/kho");
    fireEvent.click(screen.getByText("cl"));
    show("/lich-lam");
    screen.getByText("tp / tp");
    show("/kho");
    screen.getByText("cl / tp,cl");
    fireEvent.click(screen.getByText("tp"));
    show("/kho");
    expect(screen.getByText("tp / tp,cl")).toBeTruthy();
  });
});
