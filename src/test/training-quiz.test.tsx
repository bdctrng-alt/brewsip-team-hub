import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { bodyBlocks, bodyCards, quizInput, type Material } from "@/lib/operations";

const answer = vi.fn();
const quiz = vi.fn();
vi.mock("@tanstack/react-start", async (o) => ({
  ...(await o<typeof import("@tanstack/react-start")>()),
  useServerFn: (f: unknown) => f,
}));
vi.mock("@/lib/operations.functions", () => ({
  getQuiz: () => quiz(),
  answerQuiz: (d: unknown) => answer(d),
  acknowledgeTraining: vi.fn(),
  getQuizToEdit: vi.fn(),
  saveQuiz: vi.fn(),
  readOperationalFile: vi.fn(),
  uploadOperationalFile: vi.fn(),
}));
vi.mock("@/components/AuthProvider", () => ({ useAuth: () => ({ access: { userId: "u" } }) }));
import { LearnedStep, ReadersButton, TrainingReader } from "@/components/TrainingQuiz";

const wrap = (x: React.ReactNode) =>
  render(<QueryClientProvider client={new QueryClient()}>{x}</QueryClientProvider>);
const m = { id: "m", revision: 3 } as Material;

describe("bodyBlocks", () => {
  it("splits headings, bullets and paragraphs", () => {
    expect(bodyBlocks("a\nb\n\nc\n## H\n- x\n- y\nz")).toEqual([
      { kind: "text", text: "a\nb" },
      { kind: "text", text: "c" },
      { kind: "head", text: "H" },
      { kind: "list", items: ["x", "y"] },
      { kind: "text", text: "z" },
    ]);
  });
});

describe("LearnedStep", () => {
  const questions = [
    { q: "Q1", options: ["a1", "b1"] },
    { q: "Q2", options: ["a2", "b2"] },
  ];
  it("asks every question, shows the wrong one, and cannot be sent again unchanged", async () => {
    quiz.mockResolvedValue({ questions, can_answer: true });
    answer.mockResolvedValue({ passed: false, wrong: [{ i: 1, hint: "mục 2" }] });
    wrap(<LearnedStep material={m} done={false} />);
    fireEvent.click(await screen.findByLabelText("a1"));
    expect(
      (screen.getByRole("button", { name: "Còn 1 câu chưa trả lời" }) as HTMLButtonElement)
        .disabled,
    ).toBe(true);
    fireEvent.click(screen.getByLabelText("b2"));
    const send = screen.getByRole("button", { name: /Tôi đã đọc, hiểu/ }) as HTMLButtonElement;
    fireEvent.click(send);
    await waitFor(() =>
      expect(answer).toHaveBeenCalledWith({ data: { id: "m", revision: 3, answers: [0, 1] } }),
    );
    expect(await screen.findByText(/Đọc lại: mục 2/)).toBeTruthy();
    expect(send.disabled).toBe(true);
    fireEvent.click(screen.getByLabelText("a2"));
    expect(send.disabled).toBe(false);
  });
  it("without questions keeps the plain button", async () => {
    quiz.mockResolvedValue({ questions: [], can_answer: true });
    wrap(<LearnedStep material={m} done={false} />);
    expect(await screen.findByRole("button", { name: "Tôi đã học xong" })).toBeTruthy();
  });
});

it("ReadersButton names who has not learned it", () => {
  const p = (name: string, done_at: string | null, tries: number) => ({
    user_id: name,
    name,
    role: "staff",
    done_at,
    tries,
  });
  wrap(
    <ReadersButton title="T" people={[p("An", null, 2), p("Bình", "2026-12-31T03:00:00Z", 1)]} />,
  );
  fireEvent.click(screen.getByRole("button", { name: "Đã học 1/2 người" }));
  expect(screen.getByText("Chưa học (1)")).toBeTruthy();
  expect(screen.getByText(/Đã trả lời 2 lần, chưa đúng hết/)).toBeTruthy();
  expect(screen.getByText(/đúng hết ngay lần đầu/)).toBeTruthy();
});

it("quizInput refuses an empty answer", () => {
  const q = { q: "x", options: ["a", ""], right: 0, hint: "" };
  expect(
    quizInput.safeParse({ id: "00000000-0000-4000-8000-000000000001", questions: [q] }).success,
  ).toBe(false);
});

describe("TrainingReader", () => {
  const text = "Mở đầu\n\n## A\n- trừ **5 điểm**\n\n## B\n- b\n\n## C\n- c";
  it("one card per heading, the end only on the last card", () => {
    expect(bodyCards(text)).toHaveLength(4);
    expect(bodyCards("## A\n- a\n## B\n- b")).toBeNull();
    render(<TrainingReader text={text}>HẾT</TrainingReader>);
    expect(screen.getByText("Thẻ 1/4")).toBeTruthy();
    fireEvent.click(screen.getByText("Tiếp"));
    expect(screen.getByText("5 điểm").tagName).toBe("B");
    expect(screen.queryByText("b")).toBeNull();
    fireEvent.click(screen.getByText("Tiếp"));
    expect(screen.queryByText("HẾT")).toBeNull();
    fireEvent.click(screen.getByText("Tiếp"));
    expect(screen.getByText("HẾT")).toBeTruthy();
    expect(screen.queryByText("Tiếp")).toBeNull();
  });
});
