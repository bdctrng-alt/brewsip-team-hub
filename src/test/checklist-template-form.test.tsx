import { expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const save = vi.hoisted(() => vi.fn(async (_: { data: { items: unknown[] } }) => ({})));
vi.mock("@tanstack/react-start", () => ({ useServerFn: (f: unknown) => f }));
const share = vi.hoisted(() => vi.fn(async (_: { data: SharedTasks }) => ({ ok: true })));
const list = vi.hoisted(() => vi.fn(async () => ({ templates: [] as unknown[] })));
vi.mock("@/lib/operations.functions", () => ({
  saveTemplate: save,
  listChecklists: list,
  addTasksToShifts: share,
}));
vi.mock("@/components/ChecklistDay", () => ({ useChecklistDay: () => ({ data: undefined }) }));
vi.mock("@/components/OperationalUI", async () => {
  const { useMutation } = await import("@tanstack/react-query");
  return {
    OperationError: ({ error }: { error: string }) => (error ? <p role="alert">{error}</p> : null),
    useOperationalWrite: (
      f: (d: unknown) => Promise<unknown>,
      onSuccess: (r: unknown) => void = () => {},
    ) => ({ ...useMutation({ mutationFn: f, onSuccess }), clearError: () => {} }),
  };
});
import { TemplateForm } from "@/components/ChecklistForms";
import { QuickAddTask } from "@/components/QuickAddTask";
import { addToShifts, type SharedTasks } from "@/lib/checklist";
import { CopyTemplate } from "@/components/CopyTemplate";
import { templateInput, type Template } from "@/lib/operations";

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

it("warns when another template is already on for the same shift", async () => {
  const other = { id: "x", is_active: true, slot: "morning", kind: "shift", name: "Mẫu cũ", items };
  list.mockResolvedValueOnce({ templates: [{ ...other, slot: "evening", name: "Tối" }, other] });
  open();
  expect(await screen.findByText(/đang dùng mẫu “Mẫu cũ”/)).toBeTruthy();
});

it("copies a template to another store, switched off and with every option but the person", async () => {
  save.mockClear();
  const full = {
    ...items[0],
    weight: 3,
    weekdays: [1, 5],
    transferable: false,
    no_early: true,
    open_from: "16:30",
    guide: "Lau khô",
    category: "Vệ sinh",
    priority: "high",
  };
  const source = {
    id: "33333333-3333-4333-8333-333333333333",
    store_id: store,
    name: "Checklist ca sáng",
    kind: "shift",
    slot: "morning",
    is_active: true,
    version: 4,
    items: [{ ...full, time: "18h", assignee: store }, items[1]],
  } as unknown as Template;
  const other = "44444444-4444-4444-8444-444444444444";
  const made = { id: "copy" };
  save.mockResolvedValueOnce(made);
  const onOpenCopy = vi.fn();
  render(
    <QueryClientProvider client={new QueryClient()}>
      <CopyTemplate
        t={source}
        stores={[{ id: other, store_name: "Cát Linh" }]}
        onOpenCopy={onOpenCopy}
      />
    </QueryClientProvider>,
  );
  tap("Sao chép");
  tap("Chép sang Cát Linh");
  fireEvent.click(await screen.findByRole("button", { name: "Mở bản sao" }));
  expect(onOpenCopy).toHaveBeenCalledWith(made);
  const sent = save.mock.calls[0]![0].data as unknown as Template;
  expect(templateInput.safeParse(sent).success).toBe(true);
  expect(sent).toMatchObject({ store_id: other, is_active: false, slot: "morning" });
  expect(sent).not.toHaveProperty("id");
  const ids = sent.items.map((i) => i.id);
  expect(ids).not.toContain(items[0]!.id);
  expect(sent.items).toEqual([
    { ...full, id: ids[0] },
    { ...items[1], id: ids[1] },
  ]);
});

const uuid = (n: number) => `55555555-5555-4555-8555-55555555555${n}`;
const inUse = [
  { id: uuid(1), slot: "afternoon", items: [item(3, "Bật  nhạc", true)] },
  { id: uuid(2), slot: "evening", items: [item(4, "Tắt đèn", true)] },
].map((t) => ({ ...t, store_id: store, name: t.slot, kind: "shift", is_active: true, version: 1 }));

it("gives a task of this template to another shift when the form is saved", async () => {
  share.mockClear();
  list.mockResolvedValueOnce({ templates: inUse });
  open();
  tap(/Lau kính/);
  fireEvent.click(await screen.findByRole("button", { name: "Ca tối" }));
  expect(screen.getByRole<HTMLButtonElement>("button", { name: /Ca sáng/ }).disabled).toBe(true);
  tap("Lưu mẫu checklist");
  await waitFor(() => expect(save).toHaveBeenCalled());
  expect(share.mock.calls[0]![0].data).toMatchObject({
    store_id: store,
    adds: [{ slot: "evening", item: { label: "Lau kính" } }],
  });
  expect(saved()).toEqual(items);
});

it("adds a new task to the ticked shifts from outside, not to one that has it", async () => {
  share.mockClear();
  const morning = { ...inUse[1]!, id: uuid(3), slot: "morning", name: "morning" };
  list.mockResolvedValue({ templates: [...inUse, morning] });
  render(
    <QueryClientProvider client={new QueryClient()}>
      <QuickAddTask storeId={store} storeName="Thái Phiên" onClose={() => {}} />
    </QueryClientProvider>,
  );
  for (const s of ["Ca tối", "Ca chiều", "Ca sáng"])
    fireEvent.click(await screen.findByRole("button", { name: s }));
  fireEvent.change(screen.getByLabelText("Tên việc"), { target: { value: " bật nhạc " } });
  expect(screen.getByRole("button", { name: /Ca chiều/ }).textContent).toContain("đã có");
  tap("Nhẹ");
  const ticks = ["Phải xong trong ca", "Không cho làm trước", "Ưu tiên cao"];
  for (const t of ticks) fireEvent.click(screen.getByLabelText(t));
  tap("Thêm vào 2 ca");
  await screen.findByText(/Đã thêm “bật nhạc” vào ca sáng, ca tối/);
  expect(
    share.mock.calls[0]![0].data.adds.map((a) => [a.slot, a.item.label, a.item.weight]),
  ).toEqual([
    ["morning", "bật nhạc", 1],
    ["evening", "bật nhạc", 1],
  ]);
  for (const a of share.mock.calls[0]![0].data.adds)
    expect(a.item).toMatchObject({ transferable: false, no_early: true, priority: "high" });
  expect(screen.getByLabelText<HTMLInputElement>("Tên việc").value).toBe("");
  for (const t of ticks) expect(screen.getByLabelText<HTMLInputElement>(t).checked).toBe(false);
});

it("adds once however often it is sent, and leaves the person and the hour behind", () => {
  const lists = inUse as unknown as Template[];
  const one = { ...item(5, "Kiểm hạn dùng", true), weight: 3, no_early: true };
  const task = { ...one, open_from: "16:30", assignee: store };
  const adds = [
    { slot: "evening" as const, item: task },
    { slot: "evening" as const, item: { ...task, label: "KIỂM HẠN DÙNG" } },
  ];
  const once = addToShifts(lists, adds);
  expect(once).toHaveLength(1);
  expect(once[0]!.items).toEqual([inUse[1]!.items[0], { ...one, id: once[0]!.items[1]!.id }]);
  expect(once[0]!.items[1]!.id).not.toBe(one.id);
  expect(addToShifts(once, adds)).toEqual([]);
  expect(() => addToShifts(lists, [{ slot: "morning", item: task }])).toThrow(
    /Ca sáng chưa có mẫu/,
  );
});
