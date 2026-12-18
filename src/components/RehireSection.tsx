import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getStatusEvents, rehireEmployee } from "@/lib/rehire.functions";
import { eventText } from "@/lib/rehire";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";

const today = () => {
  const d = new Date(Date.now() + 7 * 3600 * 1000); // Việt Nam
  return d.toISOString().slice(0, 10);
};

/**
 * Nghỉ việc / quay lại làm (SQL 25). Only Owner or the store's Partner see "Cho quay lại làm";
 * a reason and the return date are required and kept with who did it.
 */
export function RehireSection({
  employeeId,
  status,
  onRehired,
}: {
  employeeId: string;
  status: string;
  onRehired: () => void;
}) {
  const { access } = useAuth();
  const load = useServerFn(getStatusEvents);
  const q = useQuery({
    queryKey: ["v1-employees", "status-events", access?.userId, employeeId, status],
    queryFn: () => load({ data: { employee_id: employeeId } }),
    enabled: !!access,
    retry: false,
  });
  const [open, setOpen] = useState(false);
  // Before SQL 25 is applied (or without permission) the section stays hidden.
  if (q.isPending || q.error || !q.data) return null;
  const { can_rehire, events } = q.data;
  if (!events.length && !can_rehire) return null;
  return (
    <section aria-label="Nghỉ việc và quay lại làm" className="space-y-2">
      <h2 className="font-semibold">Nghỉ việc và quay lại làm</h2>
      {status === "resigned" && (
        <p className="text-sm text-muted-foreground">
          Người này đã nghỉ việc, tài khoản đăng nhập bị khóa.
          {!can_rehire && " Chỉ Owner hoặc Partner được cho quay lại làm."}
        </p>
      )}
      {can_rehire &&
        (open ? (
          <RehireForm
            employeeId={employeeId}
            onCancel={() => setOpen(false)}
            onDone={() => {
              setOpen(false);
              onRehired();
            }}
          />
        ) : (
          <Button variant="outline" size="sm" onClick={() => setOpen(true)}>
            Cho quay lại làm
          </Button>
        ))}
      {events.length > 0 && (
        <ul className="space-y-2 text-sm">
          {events.map((e) => (
            <li key={e.id} className="rounded-lg bg-muted p-3">
              <p>{eventText(e)}</p>
              <p className="text-xs text-muted-foreground">
                {e.by ?? "Hệ thống"} · {new Date(e.at).toLocaleString("vi-VN")}
              </p>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function RehireForm({
  employeeId,
  onCancel,
  onDone,
}: {
  employeeId: string;
  onCancel: () => void;
  onDone: () => void;
}) {
  const save = useServerFn(rehireEmployee);
  const client = useQueryClient();
  const [date, setDate] = useState(today());
  const [reason, setReason] = useState("");
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async () => {
      try {
        await save({ data: { employee_id: employeeId, return_date: date, reason } });
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await Promise.all([
        client.invalidateQueries({ queryKey: ["v1-employees"] }),
        client.invalidateQueries({ queryKey: ["v1-dashboard"] }),
      ]);
      onDone();
    },
  });
  return (
    <form
      className="space-y-3 rounded-lg border p-3"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate();
      }}
    >
      <div className="grid gap-3 sm:grid-cols-2">
        <div>
          <Label htmlFor={`rehire-date-${employeeId}`}>Ngày quay lại làm</Label>
          <Input
            id={`rehire-date-${employeeId}`}
            type="date"
            required
            value={date}
            onChange={(e) => setDate(e.target.value)}
          />
        </div>
        <div>
          <Label htmlFor={`rehire-reason-${employeeId}`}>Lý do</Label>
          <Input
            id={`rehire-reason-${employeeId}`}
            required
            maxLength={1000}
            placeholder="Ví dụ: quay lại làm part-time"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
        </div>
      </div>
      <p className="text-xs text-muted-foreground">
        Trạng thái chuyển về "Đang làm" và tài khoản đăng nhập (nếu có) được mở khóa.
      </p>
      {error && (
        <p role="alert" className="text-sm text-destructive">
          {error}
        </p>
      )}
      <div className="flex gap-2">
        <Button type="submit" disabled={m.isPending || !reason.trim() || !date}>
          {m.isPending ? "Đang lưu…" : "Xác nhận quay lại làm"}
        </Button>
        <Button type="button" variant="ghost" onClick={onCancel}>
          Hủy
        </Button>
      </div>
    </form>
  );
}
