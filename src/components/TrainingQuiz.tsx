import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { LoadError } from "./LoadError";
import { OperationError, useOperationalWrite } from "./OperationalUI";
import { useSave } from "./useSave";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { Input } from "./ui/input";
import { ROLES } from "@/lib/nav";
import {
  acknowledgeTraining,
  answerQuiz,
  getQuiz,
  getQuizToEdit,
  saveQuiz,
} from "@/lib/operations.functions";
import {
  bodyBlocks,
  type Material,
  type MaterialReaders,
  type QuizDraft,
  type QuizResult,
} from "@/lib/operations";

/** "## " starts a heading and "- " a bullet, so a long rule book can be read on a phone. */
export function TrainingBody({ text }: { text: string }) {
  if (!text)
    return <p className="rounded-lg bg-muted p-4 text-sm">Tài liệu không có nội dung văn bản.</p>;
  return (
    <div className="space-y-2 rounded-lg bg-muted p-4 text-[15px] leading-relaxed">
      {bodyBlocks(text).map((b, i) =>
        b.kind === "head" ? (
          <h3 key={i} className="pt-3 text-base font-bold first:pt-0">
            {b.text}
          </h3>
        ) : b.kind === "list" ? (
          <ul key={i} className="list-disc space-y-1 pl-5">
            {b.items.map((x, j) => (
              <li key={j}>{x}</li>
            ))}
          </ul>
        ) : (
          <p key={i} className="whitespace-pre-wrap">
            {b.text}
          </p>
        ),
      )}
    </div>
  );
}

/** The end of a material: its questions when it has any, else the plain "Tôi đã học xong" (SQL 108). */
export function LearnedStep({ material, done }: { material: Material; done: boolean }) {
  const { access } = useAuth();
  const load = useServerFn(getQuiz);
  const quiz = useQuery({
    queryKey: ["v1-training", "quiz", access?.userId, material.id, material.revision],
    queryFn: () => load({ data: { id: material.id } }),
    enabled: !!access && !done,
    retry: false,
  });
  const ackFn = useServerFn(acknowledgeTraining);
  const ack = useOperationalWrite((d: { id: string; revision: number }) => ackFn({ data: d }));
  if (done)
    return (
      <p role="status" className="rounded-lg bg-green-50 p-4 font-semibold text-green-800">
        ✓ Bạn đã học xong
      </p>
    );
  if (quiz.error)
    return <LoadError text={quiz.error.message} onRetry={() => void quiz.refetch()} />;
  if (!quiz.data) return <p role="status">Đang tải…</p>;
  if (quiz.data.questions.length && !quiz.data.can_answer)
    return (
      <p className="text-sm text-muted-foreground">
        Cuối bài có {quiz.data.questions.length} câu hỏi dành cho người phải học bài này.
      </p>
    );
  if (quiz.data.questions.length)
    return <QuizForm material={material} questions={quiz.data.questions} />;
  return (
    <>
      <OperationError error={ack.error} />
      <Button
        disabled={ack.isPending}
        onClick={() => ack.mutate({ id: material.id, revision: material.revision })}
      >
        Tôi đã học xong
      </Button>
    </>
  );
}

function QuizForm({
  material,
  questions,
}: {
  material: Material;
  questions: { q: string; options: string[] }[];
}) {
  const [picked, setPicked] = useState<Record<number, number>>({});
  const [wrong, setWrong] = useState<QuizResult["wrong"]>([]);
  const send = useServerFn(answerQuiz);
  const w = useOperationalWrite(
    (answers: number[]) =>
      send({ data: { id: material.id, revision: material.revision, answers } }),
    (r) => setWrong(r.wrong),
    true,
  );
  const left = questions.filter((_, i) => picked[i] === undefined).length;
  return (
    <section aria-label="Câu hỏi kiểm tra" className="space-y-4">
      <div>
        <h3 className="text-lg font-bold">Câu hỏi kiểm tra</h3>
        <p className="text-sm text-muted-foreground">
          Trả lời đúng cả {questions.length} câu thì mới tính là đã đọc hiểu. Sai thì đọc lại bài
          rồi chọn lại.
        </p>
      </div>
      {questions.map((q, i) => {
        const bad = wrong.find((x) => x.i === i);
        return (
          <fieldset
            key={i}
            className={`rounded-xl border p-3 ${bad ? "border-red-400 bg-red-50" : ""}`}
          >
            <legend className="sr-only">Câu {i + 1}</legend>
            <p className="mb-2 font-semibold">
              {i + 1}. {q.q}
            </p>
            {q.options.map((o, j) => (
              <label key={j} className="flex min-h-11 cursor-pointer items-center gap-3 py-1">
                <input
                  type="radio"
                  className="size-5 shrink-0"
                  name={`q-${material.id}-${i}`}
                  checked={picked[i] === j}
                  onChange={() => {
                    setPicked({ ...picked, [i]: j });
                    setWrong(wrong.filter((x) => x.i !== i));
                  }}
                />
                <span>{o}</span>
              </label>
            ))}
            {bad && (
              <p className="mt-1 text-sm font-medium text-red-700">
                Chưa đúng.{bad.hint ? ` Đọc lại: ${bad.hint}.` : " Đọc lại bài rồi chọn lại."}
              </p>
            )}
          </fieldset>
        );
      })}
      {wrong.length > 0 && (
        <p role="alert" className="font-semibold text-red-700">
          Còn {wrong.length} câu chưa đúng, xem các câu tô đỏ ở trên.
        </p>
      )}
      <OperationError error={w.error} />
      <Button
        className="min-h-12 w-full"
        disabled={left > 0 || wrong.length > 0 || w.isPending}
        onClick={() => w.mutate(questions.map((_, i) => picked[i]!))}
      >
        {w.isPending
          ? "Đang gửi…"
          : left > 0
            ? `Còn ${left} câu chưa trả lời`
            : "Tôi đã đọc, hiểu và sẽ làm theo"}
      </Button>
    </section>
  );
}

const EMPTY: QuizDraft = { q: "", options: ["", ""], right: 0, hint: "" };

/** Writing the questions, inside "Chỉnh sửa tài liệu". Changing them does not make anybody read again. */
export function QuizEditor({ id }: { id: string }) {
  const { access } = useAuth();
  const load = useServerFn(getQuizToEdit);
  const quiz = useQuery({
    queryKey: ["v1-training", "quiz-edit", access?.userId, id],
    queryFn: () => load({ data: { id } }),
    enabled: !!access,
    retry: false,
  });
  const [draft, setDraft] = useState<QuizDraft[] | null>(null);
  const fn = useServerFn(saveQuiz);
  const save = useSave(
    (questions: QuizDraft[]) => fn({ data: { id, questions } }),
    ["v1-training"],
    () => setDraft(null),
  );
  if (quiz.error)
    return <LoadError text={quiz.error.message} onRetry={() => void quiz.refetch()} />;
  if (!quiz.data) return <p role="status">Đang tải…</p>;
  const list = draft ?? quiz.data.questions;
  const set = (i: number, q: Partial<QuizDraft>) =>
    setDraft(list.map((x, k) => (k === i ? { ...x, ...q } : x)));
  return (
    <details className="rounded-lg border p-3">
      <summary className="min-h-8 cursor-pointer font-semibold">
        Câu hỏi kiểm tra cuối bài ({list.length})
      </summary>
      <p className="my-2 text-xs text-muted-foreground">
        Có câu hỏi thì nhân viên phải trả lời đúng hết mới tính là đã học xong. Chấm tròn = câu
        đúng. Sửa câu hỏi thì người đã học xong không phải học lại.
      </p>
      {!quiz.data.can_edit ? (
        <p className="text-sm">
          Tài liệu đang áp dụng nên chỉ người duyệt tài liệu sửa được câu hỏi.
        </p>
      ) : (
        <div className="space-y-3">
          {list.map((q, i) => (
            <div key={i} className="space-y-2 rounded-lg bg-muted p-3">
              <Input
                aria-label={`Câu hỏi ${i + 1}`}
                placeholder={`Câu hỏi ${i + 1}`}
                value={q.q}
                onChange={(e) => set(i, { q: e.target.value })}
              />
              {q.options.map((o, j) => (
                <div key={j} className="flex items-center gap-2">
                  <input
                    type="radio"
                    className="size-5 shrink-0"
                    aria-label={`Câu ${i + 1}: đáp án ${j + 1} là đúng`}
                    name={`right-${id}-${i}`}
                    checked={q.right === j}
                    onChange={() => set(i, { right: j })}
                  />
                  <Input
                    aria-label={`Câu ${i + 1}, đáp án ${j + 1}`}
                    placeholder={`Đáp án ${j + 1}`}
                    value={o}
                    onChange={(e) =>
                      set(i, { options: q.options.map((x, k) => (k === j ? e.target.value : x)) })
                    }
                  />
                  {q.options.length > 2 && (
                    <Button
                      type="button"
                      size="sm"
                      variant="ghost"
                      aria-label={`Câu ${i + 1}: bỏ đáp án ${j + 1}`}
                      onClick={() =>
                        set(i, {
                          options: q.options.filter((_, k) => k !== j),
                          right: q.right === j ? 0 : q.right > j ? q.right - 1 : q.right,
                        })
                      }
                    >
                      Bỏ
                    </Button>
                  )}
                </div>
              ))}
              <Input
                aria-label={`Câu ${i + 1}: trả lời sai thì đọc lại phần nào`}
                placeholder="Trả lời sai thì đọc lại phần nào? Ví dụ: Mục 3"
                value={q.hint}
                onChange={(e) => set(i, { hint: e.target.value })}
              />
              <div className="flex flex-wrap gap-2">
                {q.options.length < 5 && (
                  <Button
                    type="button"
                    size="sm"
                    variant="outline"
                    onClick={() => set(i, { options: [...q.options, ""] })}
                  >
                    Thêm đáp án
                  </Button>
                )}
                <Button
                  type="button"
                  size="sm"
                  variant="ghost"
                  onClick={() => setDraft(list.filter((_, k) => k !== i))}
                >
                  Xóa câu này
                </Button>
              </div>
            </div>
          ))}
          <OperationError error={save.error} />
          <div className="flex flex-wrap gap-2">
            <Button type="button" variant="outline" onClick={() => setDraft([...list, EMPTY])}>
              Thêm câu hỏi
            </Button>
            <Button
              type="button"
              disabled={!draft || save.pending}
              onClick={() => draft && save.run(draft)}
            >
              Lưu câu hỏi
            </Button>
          </div>
        </div>
      )}
    </details>
  );
}

const when = (at: string) =>
  new Date(at).toLocaleString("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh",
    hour: "2-digit",
    minute: "2-digit",
    day: "2-digit",
    month: "2-digit",
  });

/** Quản lý and above: how many have learned a material, and by name who has not. */
export function ReadersButton({ title, people }: { title: string } & MaterialReaders) {
  const [open, setOpen] = useState(false);
  const done = people.filter((p) => p.done_at);
  const left = people.filter((p) => !p.done_at);
  const role = (r: string) => ROLES.find((x) => x.key === r)?.label ?? "";
  return (
    <>
      <Button
        variant="outline"
        className={left.length ? "border-amber-400 bg-amber-50 text-amber-950" : ""}
        onClick={() => setOpen(true)}
      >
        Đã học {done.length}/{people.length} người
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="max-h-[90vh] overflow-y-auto">
          <DialogTitle>Ai đã học bài này?</DialogTitle>
          <DialogDescription>{title}</DialogDescription>
          <h3 className="font-semibold text-amber-800">Chưa học ({left.length})</h3>
          {left.length ? (
            <ul className="divide-y">
              {left.map((p) => (
                <li key={p.user_id} className="py-2">
                  <b>{p.name}</b>{" "}
                  <span className="text-sm text-muted-foreground">{role(p.role)}</span>
                  {p.tries > 0 && (
                    <span className="block text-sm text-amber-800">
                      Đã trả lời {p.tries} lần, chưa đúng hết
                    </span>
                  )}
                </li>
              ))}
            </ul>
          ) : (
            <p className="text-sm">Mọi người đã học xong.</p>
          )}
          <h3 className="font-semibold text-green-800">Đã học xong ({done.length})</h3>
          <ul className="divide-y">
            {done.map((p) => (
              <li key={p.user_id} className="py-2">
                <b>{p.name}</b>{" "}
                <span className="text-sm text-muted-foreground">{role(p.role)}</span>
                <span className="block text-sm">
                  {when(p.done_at!)}
                  {p.tries === 1 && " · đúng hết ngay lần đầu"}
                  {p.tries > 1 && ` · đúng hết ở lần trả lời thứ ${p.tries}`}
                </span>
              </li>
            ))}
          </ul>
        </DialogContent>
      </Dialog>
    </>
  );
}
