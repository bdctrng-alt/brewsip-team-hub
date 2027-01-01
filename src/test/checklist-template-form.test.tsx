import { expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const save = vi.hoisted(() => vi.fn(async (_: { data: { items: unknown[] } }) => ({})));
vi.mock("@tanstack/react-start", () => ({ useServerFn: (f: unknown) => f }));
vi.mock("@/lib/operations.functions", () => ({ saveTemplate: save }));
vi.mock("@/components/ChecklistDay", () => ({ useChecklistDay: () => ({ data: undefined }) }));
vi.mock("@/components/OperationalUI", async () => {
  const { useMutation } = await import("@tanstack/react-query");
  return {
    OperationError: ({ error }: { error: string }) => (error ? <p role="alert">{error}</p> : null),
    useOperationalWrite: (f: (d: unknown) => Promise<unknown>) => useMutation({ mutationFn: f }),
  };
});
import { TemplateForm } from "@/components/ChecklistForms";

const store = "11111111-1111-4111-8111-111111111111";
const item = (n: number, label: string, required: boolean) => ({
  id: `22222222-2222-4222-8222-22222222222${n}`,
  label,
  required,
  evidence_required: false,
});

it("has no Bắt buộc box, and saving keeps what the template already holds", async () => {
  const items = [item(1, "Lau kính", false), item(2, "Chốt két", true)];
  const template = {
    id: "33333333-3333-4333-8333-333333333333",
    store_id: store,
    name: "Checklist ca sáng",
    kind: "shift",
    slot: "morning",
    is_active: true,
    version: 1,
    items,
  } as unknown as React.ComponentProps<typeof TemplateForm>["template"];
  render(
    <QueryClientProvider client={new QueryClient()}>
      <TemplateForm template={template} storeId={store} onClose={() => {}} />
    </QueryClientProvider>,
  );
  expect(screen.queryByLabelText("Bắt buộc")).toBeNull();
  expect(screen.getAllByLabelText("Cần chụp ảnh")).toHaveLength(2);
  expect(screen.getByLabelText("Mức việc Lau kính")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Lưu mẫu checklist" }));
  await waitFor(() => expect(save).toHaveBeenCalled());
  expect(save.mock.calls[0]![0].data.items).toMatchObject(items);
});
