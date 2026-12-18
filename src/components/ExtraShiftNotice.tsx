import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { BellRing } from "lucide-react";
import { markShiftsSeen } from "@/lib/schedule.functions";
import { dayLabel } from "@/lib/schedule";
import { Button } from "@/components/ui/button";

type Extra = { id: string; date: string; shift_name: string; start: string; end: string };

/**
 * Owner 2026-12-17: a manager may put someone in a shift they did not register for. Once the
 * week is published, the person sees it here and confirms with "Đã xem"; the manager sees that.
 */
export function ExtraShiftNotice({ shifts }: { shifts: Extra[] }) {
  const client = useQueryClient();
  const action = useServerFn(markShiftsSeen);
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async () => {
      try {
        await action({ data: { ids: shifts.map((s) => s.id) } });
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await Promise.all(
        ["v1-schedule", "v1-my-shifts"].map((k) => client.invalidateQueries({ queryKey: [k] })),
      );
    },
  });
  if (shifts.length === 0) return null;
  return (
    <section
      role="alert"
      aria-label="Ca được xếp thêm"
      className="mb-5 rounded-xl border border-amber-400 bg-amber-50 p-4 text-sm text-amber-950"
    >
      <h2 className="mb-1 flex items-center gap-2 font-semibold">
        <BellRing className="size-4" /> Quản lý xếp bạn thêm ca ngoài giờ bạn đã đăng ký
      </h2>
      <ul className="mb-3 list-disc pl-5">
        {shifts.map((s) => (
          <li key={s.id}>
            <b>{dayLabel(s.date)}</b>: {s.shift_name} {s.start}–{s.end}
          </li>
        ))}
      </ul>
      <p className="mb-3">Nếu không đi làm được, báo ngay cho Quản lý.</p>
      <Button size="sm" disabled={m.isPending} onClick={() => m.mutate()}>
        Đã xem
      </Button>
      {error && <p className="mt-2 text-red-700">{error}</p>}
    </section>
  );
}
