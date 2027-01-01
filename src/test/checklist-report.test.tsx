import { beforeEach, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const call = vi.hoisted(() => vi.fn());
vi.mock("@tanstack/react-start", () => ({
  useServerFn: (f: string) => (a: { data: unknown }) => call(f, a?.data),
}));
vi.mock("@tanstack/react-router", () => ({
  Link: ({ children }: { children: React.ReactNode }) => <a href="/vi-pham">{children}</a>,
}));
vi.mock("@/lib/checklist.functions", () => ({
  actOnTask: "act",
  actOnMany: "many",
  getChecklistDay: "day",
  getTaskHistory: "history",
  getChecklistBacklog: "backlog",
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
vi.mock("@/components/OperationalUI", () => ({
  FileUpload: () => null,
  PrivateFile: () => null,
  OperationError: ({ error }: { error: string }) => (error ? <p role="alert">{error}</p> : null),
}));
import { ChecklistDay as DayPage, TaskCard } from "@/components/ChecklistDay";
import { ChecklistBacklog } from "@/components/ChecklistBacklog";
import { isOld, reportPoints, taskCost, type ChecklistDay, type Task } from "@/lib/checklist";

const task = {
  id: "t1",
  label: "Xả nước thùng đá",
  priority: "normal",
  origin_date: "2026-12-28",
  origin_slot: "morning",
  holder_date: "2026-12-28",
  holder_slot: "morning",
  due_at: "2026-12-28T05:00:00Z",
  status: "completed",
  done_name: "Lan",
  done_slot: "morning",
  done_at: "2026-12-28T03:00:00Z",
  transferable: true,
  carry_count: 0,
  review_status: "none",
  moves: [],
  decisions: [],
  extra_reasons: [],
  evidence_paths: [],
  mine: false,
} as unknown as Task;
const day = (more: object = {}) =>
  ({
    today: "2026-12-28",
    now_slot: "morning",
    can_manage: true,
    staff: [],
    slots: [],
    report_rules: { ticked: 5, undone: 3 },
    ...more,
  }) as unknown as ChecklistDay;
const show = (ui: React.ReactNode) =>
  render(<QueryClientProvider client={new QueryClient()}>{ui}</QueryClientProvider>);
let backlog: object;
let dayData: object;
beforeEach(() => {
  call.mockReset();
  call.mockImplementation((fn: string) =>
    Promise.resolve(
      fn === "history"
        ? { created_at: task.due_at, created_by: null, moves: [], events: [] }
        : fn === "backlog"
          ? backlog
          : fn === "day"
            ? dayData
            : fn === "many"
              ? { done: 2, left: 0, why: null }
              : task,
    ),
  );
});
const open = (t: Task, d: ChecklistDay) => {
  show(<TaskCard t={t} d={d} />);
  fireEvent.click(screen.getByRole("button", { name: `Chi tiết: ${t.label}` }));
};

it("ticked but not done: one button with the name and the points, a typed reason is kept", async () => {
  open(task, day());
  const cut = screen.getByRole("button", { name: "Chưa làm: trừ Lan 5 điểm" });
  fireEvent.change(screen.getByLabelText("Lý do của quản lý"), { target: { value: "Còn nước" } });
  fireEvent.click(cut);
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith("act", {
      task: "t1",
      action: "reject",
      note: "Còn nước",
      report: true,
    }),
  );
});
it("ticked but not done: no reason to type, but done badly still needs one", async () => {
  open(task, day());
  expect(screen.getByRole("button", { name: /Làm rồi nhưng chưa đạt/ })).toBeDisabled();
  fireEvent.click(screen.getByRole("button", { name: "Chưa làm: trừ Lan 5 điểm" }));
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith("act", {
      task: "t1",
      action: "reject",
      note: "Chưa làm",
      report: true,
    }),
  );
});
it("done badly: opened again without a report", async () => {
  open(task, day());
  fireEvent.change(screen.getByLabelText("Lý do của quản lý"), { target: { value: "Chưa sạch" } });
  fireEvent.click(screen.getByRole("button", { name: /Làm rồi nhưng chưa đạt/ }));
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith("act", { task: "t1", action: "reject", note: "Chưa sạch" }),
  );
});
it.each([
  ["the database is older", task, day({ report_rules: undefined })],
  ["the rule is off", task, day({ report_rules: { ticked: null, undone: 3 } })],
  ["it is the manager's own tick", { ...task, mine: true }, day()],
])("no report offered when %s", (_, t, d) => {
  open(t, d);
  expect(screen.queryByRole("button", { name: /điểm/ })).toBeNull();
  expect(screen.getByRole("button", { name: "Không đạt, mở lại việc" })).toBeInTheDocument();
});

it("Tính lỗi: the report is optional and needs a person, those of the shift first", async () => {
  backlog = {
    can_manage: true,
    report_rules: { ticked: 5, undone: 3 },
    people: [
      { id: "a", name: "An" },
      { id: "l", name: "Lan" },
    ],
    tasks: [{ ...task, status: "pending", review_status: "pending", crew: ["l"], reports: [] }],
  };
  show(<ChecklistBacklog store="s" />);
  fireEvent.click(await screen.findByRole("button", { name: "Tính lỗi" }));
  fireEvent.change(screen.getByLabelText("Vì sao tính lỗi"), { target: { value: "Bỏ về" } });
  expect(screen.getByRole("button", { name: "Lưu, tính lỗi" })).toBeEnabled();
  fireEvent.click(screen.getByLabelText(/Lập biên bản luôn, trừ 3 điểm/));
  const save = screen.getByRole("button", { name: "Lưu và lập biên bản" });
  expect(save).toBeDisabled();
  const pick = screen.getByLabelText("Trừ điểm bạn nào");
  expect([...pick.querySelectorAll("optgroup")].map((g) => [g.label, g.textContent])).toEqual([
    ["Làm ca đó", "Lan"],
    ["Người khác", "An"],
  ]);
  fireEvent.change(pick, { target: { value: "l" } });
  fireEvent.click(save);
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith("act", {
      task: "t1",
      action: "review",
      decision: "subjective",
      note: "Bỏ về",
      report_employee: "l",
    }),
  );
});

it("points of the level: from the first month on, and a report never costs less", () => {
  const r = { ticked: 5, undone: 3, levels: [1, 2, 8], levels_from: "2027-01-01" };
  const jan = { origin_date: "2027-01-05" };
  expect(taskCost({ ...jan, weight: 1 }, r)).toBe(1);
  expect(taskCost({ origin_date: "2026-12-31", weight: 1 }, r)).toBeNull();
  expect(taskCost({ ...jan, weight: 1 }, { ticked: 5, undone: 3 })).toBeNull();
  expect(reportPoints({ ...jan, weight: 2 }, "undone", r)).toBe(3);
  expect(reportPoints({ ...jan, weight: 3 }, "undone", r)).toBe(8);
  expect(reportPoints({ ...jan, weight: 3 }, "undone", { ...r, undone: null })).toBeNull();
});
it("Tính lỗi says what everybody at fault loses, not once a report takes its place", async () => {
  backlog = {
    can_manage: true,
    report_rules: { ticked: 5, undone: 3, levels: [1, 2, 3], levels_from: "2027-01-01" },
    people: [{ id: "l", name: "Lan" }],
    tasks: [
      {
        ...task,
        origin_date: "2027-01-05",
        weight: 1,
        status: "pending",
        review_status: "pending",
        crew: ["l"],
        reports: [],
      },
    ],
  };
  show(<ChecklistBacklog store="s" />);
  fireEvent.click(await screen.findByRole("button", { name: "Tính lỗi" }));
  expect(screen.getByText(/Việc nhẹ:.*bị trừ 1 điểm/)).toBeInTheDocument();
  fireEvent.click(screen.getByLabelText(/Lập biên bản luôn/));
  expect(screen.queryByText(/Việc nhẹ:/)).toBeNull();
});

const left = { ...task, status: "transferred", review_status: "pending", carry_count: 1 };
it("Hủy việc này is on the card itself and asks once", async () => {
  backlog = { can_manage: true, tasks: [left] };
  show(<ChecklistBacklog store="s" />);
  fireEvent.click(await screen.findByRole("button", { name: "Hủy việc này" }));
  expect(call).not.toHaveBeenCalledWith("act", expect.anything());
  fireEvent.click(screen.getByRole("button", { name: "Hủy việc này" }));
  await waitFor(() => expect(call).toHaveBeenCalledWith("act", { task: "t1", action: "cancel" }));
});
it("many at once: a whole shift, each answer only for the tasks it fits", async () => {
  backlog = {
    can_manage: true,
    tasks: [
      left,
      { ...left, id: "t2", label: "Lau bàn" },
      { ...task, id: "t3", review_status: "pending" },
    ],
  };
  show(<ChecklistBacklog store="s" />);
  fireEvent.click(await screen.findByRole("button", { name: "Xử lý nhiều việc một lượt" }));
  fireEvent.click(screen.getByLabelText("Ca sáng 28/12: cả 3 việc"));
  expect(screen.getByRole("button", { name: "Không tính lỗi (3)" })).toBeEnabled();
  expect(screen.getByRole("button", { name: "Đã làm, chỉ quên tick (2)" })).toBeEnabled();
  fireEvent.click(screen.getByRole("button", { name: "Hủy, không cần làm nữa (2)" }));
  fireEvent.click(screen.getByRole("button", { name: "Hủy, không cần làm nữa (2)" }));
  await waitFor(() =>
    expect(call).toHaveBeenCalledWith("many", { tasks: ["t1", "t2"], action: "cancel" }),
  );
  expect(await screen.findByText("Đã hủy 2 việc.")).toBeInTheDocument();
});
it("nobody on the schedule: says why no list opened", async () => {
  const slot = {
    slot: "morning",
    start: "07:00",
    end: "12:00",
    busy: false,
    scheduled: 0,
    present: 0,
  };
  dayData = day({
    date: "2026-12-28",
    has_templates: true,
    tasks: [],
    can_report: true,
    slots: [{ ...slot, manned: false }],
  });
  show(<DayPage store="s" />);
  expect(await screen.findByText("Hôm nay không có ai trong lịch làm")).toBeInTheDocument();
});
it("closed days do not make a task late", () => {
  const at = "2026-12-27T05:00:00Z";
  const t = { ...left, moves: [{ at }] } as unknown as Task;
  const now = Date.parse("2026-12-28T10:00:00Z");
  expect(isOld(t, now)).toBe(true);
  expect(isOld({ ...t, closed_days: 1 }, now)).toBe(false);
});
