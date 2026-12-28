import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { markLateLevel } from "@/lib/attendance.functions";
import { lateAskedText, lateLevels, type AttendanceRecord, type LateAsked } from "@/lib/attendance";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { useSave } from "@/components/useSave";

const cost = (points: number | null) =>
  points === null ? "chưa có lỗi này trong Quy định" : points ? `trừ ${points} điểm` : "không trừ";

/**
 * Owner 2026-12-28 (SQL 86): staff ask to come late in the Zalo group, and the time of that message
 * decides. The manager picks one of three levels and sees the points before saving; points are taken
 * through an approved violation, which changing or clearing the level cancels.
 */
export function LateLevel({ r }: { r: AttendanceRecord }) {
  const marked = !!r.late_status;
  const [open, setOpen] = useState(false);
  const [level, setLevel] = useState<LateAsked | null>(r.late_asked ?? null);
  const [note, setNote] = useState("");
  const action = useServerFn(markLateLevel);
  const m = useSave(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    ["v1-attendance-day", "v1-my-attendance", "v1-inbox"],
    () => {
      setOpen(false);
      setNote("");
    },
  );
  const levels = r.late_choices && r.start ? lateLevels(r.start, r.late_choices) : null;
  const picked = levels?.find((l) => l.level === level);
  const tone = !marked
    ? "border-amber-300 bg-amber-50"
    : r.late_status === "unexcused"
      ? "border-red-300 bg-red-50"
      : "border-green-300 bg-green-50";
  return (
    <div className={`mt-2 rounded-lg border p-2 ${tone}`}>
      <p>
        <b>Muộn {r.late_minutes} phút</b> ·{" "}
        {marked ? (
          <>
            {lateAskedText(r)} ·{" "}
            <b>
              {r.late_status === "excused"
                ? "không trừ điểm"
                : r.late_points
                  ? `trừ ${r.late_points} điểm`
                  : "đã trừ điểm"}
            </b>
            {r.late_by_name && ` · ${r.late_by_name}`}
            {r.late_reason && ` · “${r.late_reason}”`}
          </>
        ) : r.self ? (
          "Chờ quản lý khác chọn mức"
        ) : (
          "Bạn này nhắn xin đi muộn lúc nào?"
        )}
      </p>
      {!r.self && marked && !open && (
        <Button className="mt-2" size="sm" variant="outline" onClick={() => setOpen(true)}>
          Đổi mức
        </Button>
      )}
      {!r.self && (!marked || open) && !levels && (
        <p className="text-xs text-muted-foreground">
          Chưa dùng được. Tải lại trang, nếu vẫn vậy thì báo Owner.
        </p>
      )}
      {!r.self && (!marked || open) && levels && (
        <>
          <fieldset className="mt-2 space-y-2">
            <legend className="sr-only">Mức đi muộn</legend>
            {levels.map((l) => (
              <label
                key={l.level}
                className={`flex min-h-11 cursor-pointer items-start gap-2 rounded-lg border bg-background p-2 ${
                  level === l.level ? "border-primary ring-1 ring-primary" : ""
                }`}
              >
                <input
                  type="radio"
                  className="mt-1"
                  name={`late-${r.id}`}
                  checked={level === l.level}
                  onChange={() => setLevel(l.level)}
                />
                <span className="flex-1">
                  <span className="font-medium">{l.title}</span>
                  <span className="block text-muted-foreground">
                    {l.when}
                    {l.note && ` · ${l.note}`}
                  </span>
                </span>
                <b className={l.points === 0 ? "text-green-700" : "text-red-700"}>
                  {cost(l.points)}
                </b>
              </label>
            ))}
          </fieldset>
          <div className="mt-2 flex flex-wrap items-center gap-2">
            <Input
              aria-label="Ghi chú"
              className="h-9 max-w-xs"
              placeholder="Ghi chú (không bắt buộc)"
              maxLength={500}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
            <Button
              size="sm"
              disabled={m.isPending || !picked || picked.points === null}
              onClick={() => picked && m.mutate({ record: r.id, level: picked.level, note })}
            >
              {picked ? `Lưu: ${cost(picked.points)}` : "Chọn một mức"}
            </Button>
            {marked && (
              <>
                <Button
                  size="sm"
                  variant="ghost"
                  disabled={m.isPending}
                  onClick={() => {
                    setLevel(null);
                    m.mutate({ record: r.id, level: "clear", note });
                  }}
                >
                  Bỏ chọn
                </Button>
                <Button size="sm" variant="ghost" onClick={() => setOpen(false)}>
                  Đóng
                </Button>
              </>
            )}
          </div>
        </>
      )}
      {m.error && (
        <p role="alert" className="mt-1 text-red-700">
          {m.error}
        </p>
      )}
    </div>
  );
}
