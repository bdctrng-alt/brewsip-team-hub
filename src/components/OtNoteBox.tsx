import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { saveOtNote } from "@/lib/attendance.functions";
import { canWriteOtNote, hoursText, outsideMinutes, type AttendanceRecord } from "@/lib/attendance";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

/** Owner 2026-12-20 (SQL 47): the staff member says why they worked past the shift; the manager sees it
 *  in "Duyệt tăng ca". Editable until the manager decides. */
export function OtNoteBox({
  r,
  onSaved,
}: {
  r: AttendanceRecord;
  onSaved?: (note: string) => void;
}) {
  const qc = useQueryClient();
  const fn = useServerFn(saveOtNote);
  const [editing, setEditing] = useState(!r.ot_note);
  const [note, setNote] = useState(r.ot_note ?? "");
  const [saved, setSaved] = useState(r.ot_note ?? "");
  const m = useMutation({
    mutationFn: (text: string) => fn({ data: { record: r.id, note: text } }),
    onSuccess: (_d, text) => {
      setSaved(text.trim());
      setEditing(false);
      onSaved?.(text.trim());
      void qc.invalidateQueries({ queryKey: ["v1-my-attendance"] });
    },
  });
  if (!canWriteOtNote(r)) return null;
  const mins = outsideMinutes(r);
  return (
    <div className="mt-2 rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm text-amber-950">
      <p>
        Bạn làm ngoài giờ ca <b>{hoursText(mins)}</b>. Quá 10 phút thì quản lý cần duyệt tăng ca.
      </p>
      {!editing && saved ? (
        <div className="mt-1 flex flex-wrap items-center gap-2">
          <span>
            Lý do bạn đã ghi: <b>{saved}</b> · chờ quản lý duyệt
          </span>
          <Button size="sm" variant="outline" onClick={() => setEditing(true)}>
            Sửa lý do
          </Button>
        </div>
      ) : (
        <form
          className="mt-2 grid gap-2"
          onSubmit={(e) => {
            e.preventDefault();
            m.mutate(note);
          }}
        >
          <Label htmlFor={`otn-${r.id}`}>Vì sao bạn ra ca muộn (hoặc vào ca sớm)?</Label>
          <Input
            id={`otn-${r.id}`}
            maxLength={500}
            placeholder="Ví dụ: khách đông, ở lại dọn quầy"
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          <div className="flex flex-wrap items-center gap-2">
            <Button size="sm" disabled={m.isPending || !note.trim()}>
              Gửi lý do cho quản lý
            </Button>
            {saved && (
              <Button size="sm" type="button" variant="ghost" onClick={() => setEditing(false)}>
                Hủy
              </Button>
            )}
            {m.error && (
              <span role="alert" className="text-red-700">
                {m.error.message}
              </span>
            )}
          </div>
        </form>
      )}
    </div>
  );
}
