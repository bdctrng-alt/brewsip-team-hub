import { expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
const save = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", async (original) => ({
  ...(await original<object>()),
  useServerFn: () => save,
}));
import { DeleteMaterial } from "@/routes/_authenticated/dao-tao";
import type { Material } from "@/lib/operations";

it("asks first, then switches the material off instead of erasing it", async () => {
  save.mockResolvedValue({});
  const m = { id: "m1", title: "Chốt ca", status: "published", revision: 3 } as Material;
  render(
    <QueryClientProvider client={new QueryClient()}>
      <DeleteMaterial m={m} />
    </QueryClientProvider>,
  );
  fireEvent.click(screen.getByRole("button", { name: "Xóa" }));
  expect(save).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Xóa" }));
  await waitFor(() => expect(save).toHaveBeenCalledOnce());
  expect(save.mock.calls[0]?.[0].data).toMatchObject({
    id: "m1",
    status: "archived",
    expected_revision: 3,
  });
});
