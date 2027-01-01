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

const items = [item(1, "Lau kính", false), item(2, "Chốt két", true)];
const onClose = vi.fn();
function open() {
  save.mockClear();
  onClose.mockClear();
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
      <TemplateForm template={template} storeId={store} onClose={onClose} />
    </QueryClientProvider>,
  );
}
const tap = (name: string | RegExp) => fireEvent.click(screen.getByRole("button", { name }));
const saved = () => save.mock.calls[0]![0].data.items;

it("has no Bắt buộc box, and saving keeps what the template already holds", async () => {
  open();
  expect(screen.queryByLabelText("Tên việc")).toBeNull();
  tap(/Lau kính/);
  expect(screen.queryByLabelText("Bắt buộc")).toBeNull();
  tap("Lưu mẫu checklist");
  await waitFor(() => expect(save).toHaveBeenCalled());
  expect(saved()).toEqual(items);
});

it("changes only the open task", async () => {
  open();
  tap(/Chốt két/);
  tap("Nặng");
  tap("T7");
  fireEvent.click(screen.getByLabelText("Chưa xong thì chuyển sang ca sau"));
  fireEvent.click(screen.getByLabelText("Cần chụp ảnh"));
  tap(/Lên/);
  tap("Lưu mẫu checklist");
  await waitFor(() => expect(save).toHaveBeenCalled());
  const changed = { weight: 3, weekdays: [6], transferable: false, evidence_required: true };
  expect(saved()).toEqual([{ ...items[1], ...changed }, items[0]]);
});

it("opens the task without a name instead of saving, and asks before dropping changes", () => {
  open();
  tap("Thêm việc");
  tap(/Lau kính/);
  tap("Lưu mẫu checklist");
  expect(save).not.toHaveBeenCalled();
  expect(screen.getByText("Việc 3 chưa có tên.")).toBeTruthy();
  expect(screen.getByLabelText<HTMLInputElement>("Tên việc").value).toBe("");
  tap("Đóng");
  expect(onClose).not.toHaveBeenCalled();
  tap("Bỏ thay đổi");
  expect(onClose).toHaveBeenCalled();
});
