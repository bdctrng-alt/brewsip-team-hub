import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import {
  answerShiftRequest,
  approveShiftRequests,
  cancelShiftRequest,
  createShiftRequest,
  decideShiftRequest,
  getRequests,
} from "@/lib/requests.functions";
import {
  KIND_LABEL,
  STATUS_LABEL,
  type RequestKind,
  type RequestShift,
  type RequestsData,
  type ShiftRequest,
} from "@/lib/requests";
import { jumpTo } from "@/lib/jump";
import { dayLabel } from "@/lib/schedule";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { BulkApprove } from "@/components/BulkApprove";
import { useSave } from "@/components/useSave";

const KEY = "v1-shift-requests";
const REFRESH = [KEY, "v1-schedule", "v1-my-shifts", "v1-attendance-day"];

function useShiftRequests(store: string, enabled = true) {
  const fetch = useServerFn(getRequests);
  return useQuery({
    queryKey: [KEY, store],
    queryFn: () => fetch({ data: { store } }),
    enabled: enabled && !!store && store !== "all",
    retry: false,
  });
}

const useAct = <T,>(action: (d: T) => Promise<unknown>, onDone?: () => void) =>
  useSave(action, REFRESH, onDone);

const shiftText = (s: { date: string; shift_name: string; start: string; end: string }) =>
  `${dayLabel(s.date)} · ${s.shift_name} ${s.start}–${s.end}`;

function RequestText({ r }: { r: ShiftRequest }) {
  return (
    <div>
      <b>{KIND_LABEL[r.kind]}</b> · {r.requester_name}: {shiftText(r)}
      {r.kind === "cover" && <> → {r.cover_name} làm hộ</>}
      {r.kind === "swap" && r.cover_date && (
        <>
          {" "}
          ⇄ {r.cover_name}:{" "}
          {shiftText({
            date: r.cover_date,
            shift_name: r.cover_shift_name ?? "",
            start: r.cover_start ?? "",
            end: r.cover_end ?? "",
          })}
        </>
      )}
      <div className="text-muted-foreground">Lý do: “{r.reason}”</div>
    </div>
  );
}

function StatusLine({ r }: { r: ShiftRequest }) {
  const color =
    r.status === "approved"
      ? "text-green-700"
      : r.status === "pending" || r.status === "waiting_cover"
        ? "text-amber-700"
        : "text-muted-foreground";
  return (
    <div className={`text-xs ${color}`}>
      {STATUS_LABEL[r.status]}
      {r.decided_by_name && ` · ${r.decided_by_name}`}
      {r.decision_note && ` · “${r.decision_note}”`}
    </div>
  );
}

/** Banner above the Lịch làm tabs: what is waiting for this person. */
export function RequestsNotice({ store, onOpen }: { store: string; onOpen: () => void }) {
  const q = useShiftRequests(store);
  if (!q.data) return null;
  const forMe = q.data.to_cover.length;
  const toDecide = q.data.can_decide
    ? q.data.to_decide.filter((r) => r.status === "pending").length
    : 0;
  if (!forMe && !toDecide) return null;
  return (
    <div className="mb-4 flex flex-wrap items-center justify-between gap-2 rounded-xl border border-amber-400 bg-amber-50 p-3 text-sm">
      <span>
        {forMe > 0 && <>Có {forMe} người nhờ bạn làm hộ / đổi ca. </>}
        {toDecide > 0 && <>Có {toDecide} yêu cầu xin nghỉ / đổi ca chờ bạn duyệt.</>}
      </span>
      <Button
        size="sm"
        onClick={() => {
          onOpen();
          jumpTo(forMe ? "shift_cover" : "shift_request");
        }}
      >
        Xem
      </Button>
    </div>
  );
}

export function ShiftRequestsTab({ store }: { store: string }) {
  const q = useShiftRequests(store);
  const approveMany = useServerFn(approveShiftRequests);
  if (q.isLoading) return <p className="text-sm text-muted-foreground">Đang tải…</p>;
  if (q.error) return <p role="alert">{q.error.message}</p>;
  const d = q.data;
  if (!d) return null;
  const first = d.to_decide.find((r) => r.status === "pending");
  return (
    <div className="space-y-6">
      <p className="text-sm text-muted-foreground">
        Xin nghỉ, nhờ người làm hộ hoặc đổi ca cho nhau phải gửi trước giờ vào ca ít nhất{" "}
        {d.lead_hours} tiếng. Nhờ làm hộ / đổi ca: người kia đồng ý trước, sau đó Quản lý duyệt thì
        lịch mới thay đổi.
      </p>
      {d.to_cover.length > 0 && (
        <section className="space-y-2" data-jump="shift_cover">
          <h3 className="font-semibold">Người khác nhờ bạn</h3>
          <ul className="space-y-2">
            {d.to_cover.map((r) => (
              <CoverRow key={r.id} r={r} />
            ))}
          </ul>
        </section>
      )}
      {d.can_decide && (
        <section className="space-y-2">
          <h3 className="font-semibold">Chờ duyệt</h3>
          <BulkApprove
            what="yêu cầu"
            items={d.to_decide
              .filter((r) => r.status === "pending")
              .map((r) => ({ id: r.id, text: <RequestText r={r} /> }))}
            run={(ids) => approveMany({ data: { ids } })}
            keys={[...REFRESH, "v1-inbox"]}
          />
          {d.to_decide.length === 0 && (
            <p className="text-sm text-muted-foreground">Không có yêu cầu nào.</p>
          )}
          <ul className="space-y-2">
            {d.to_decide.map((r) => (
              <DecideRow key={r.id} r={r} first={r === first} />
            ))}
          </ul>
        </section>
      )}
      {d.my_employee_id && <NewRequest d={d} />}
      {d.my_employee_id && (
        <section className="space-y-2">
          <h3 className="font-semibold">Yêu cầu của bạn</h3>
          {d.mine.length === 0 && (
            <p className="text-sm text-muted-foreground">Chưa có yêu cầu nào.</p>
          )}
          <ul className="space-y-2">
            {d.mine.map((r) => (
              <MineRow key={r.id} r={r} />
            ))}
          </ul>
        </section>
      )}
      {d.can_decide && d.recent.length > 0 && (
        <section className="space-y-2">
          <h3 className="font-semibold">Đã xử lý gần đây</h3>
          <ul className="space-y-2">
            {d.recent.map((r) => (
              <li key={r.id} className="rounded-xl border bg-card p-3 text-sm">
                <RequestText r={r} />
                <StatusLine r={r} />
              </li>
            ))}
          </ul>
        </section>
      )}
    </div>
  );
}

function CoverRow({ r }: { r: ShiftRequest }) {
  const action = useServerFn(answerShiftRequest);
  const m = useAct((data: { id: string; accept: boolean }) => action({ data }));
  return (
    <li className="rounded-xl border border-amber-400 bg-card p-3 text-sm">
      <RequestText r={r} />
      <div className="mt-2 flex flex-wrap gap-2">
        <Button
          size="sm"
          disabled={m.isPending}
          onClick={() => m.mutate({ id: r.id, accept: true })}
        >
          Đồng ý
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={m.isPending}
          onClick={() => m.mutate({ id: r.id, accept: false })}
        >
          Từ chối
        </Button>
        {m.error && (
          <span role="alert" className="text-red-700">
            {m.error}
          </span>
        )}
      </div>
    </li>
  );
}

function DecideRow({ r, first }: { r: ShiftRequest; first: boolean }) {
  const [note, setNote] = useState("");
  const action = useServerFn(decideShiftRequest);
  const m = useAct((data: { id: string; approve: boolean; note: string }) => action({ data }));
  return (
    <li
      data-jump={first ? "shift_request" : undefined}
      className={`rounded-xl border bg-card p-3 text-sm ${r.status === "pending" ? "border-amber-400" : ""}`}
    >
      <RequestText r={r} />
      <StatusLine r={r} />
      {r.status === "pending" && (
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <Input
            className="h-8 w-56"
            maxLength={500}
            placeholder="Ghi chú (không bắt buộc)"
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          <Button
            size="sm"
            disabled={m.isPending}
            onClick={() => m.mutate({ id: r.id, approve: true, note })}
          >
            Duyệt
          </Button>
          <Button
            size="sm"
            variant="outline"
            disabled={m.isPending}
            onClick={() => m.mutate({ id: r.id, approve: false, note })}
          >
            Từ chối
          </Button>
          {m.error && (
            <span role="alert" className="text-red-700">
              {m.error}
            </span>
          )}
        </div>
      )}
    </li>
  );
}

function MineRow({ r }: { r: ShiftRequest }) {
  const action = useServerFn(cancelShiftRequest);
  const m = useAct((data: { id: string }) => action({ data }));
  const open = r.status === "pending" || r.status === "waiting_cover";
  return (
    <li className="rounded-xl border bg-card p-3 text-sm">
      <RequestText r={r} />
      <div className="flex flex-wrap items-center justify-between gap-2">
        <StatusLine r={r} />
        {open && (
          <Button
            size="sm"
            variant="ghost"
            disabled={m.isPending}
            onClick={() => m.mutate({ id: r.id })}
          >
            Hủy yêu cầu
          </Button>
        )}
      </div>
      {m.error && (
        <span role="alert" className="text-red-700">
          {m.error}
        </span>
      )}
    </li>
  );
}

function NewRequest({ d }: { d: RequestsData }) {
  const [kind, setKind] = useState<RequestKind>("leave");
  const [shift, setShift] = useState("");
  const [cover, setCover] = useState("");
  const [their, setTheir] = useState("");
  const [reason, setReason] = useState("");
  const [sent, setSent] = useState(false);
  const action = useServerFn(createShiftRequest);
  const m = useAct(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    () => {
      setShift("");
      setCover("");
      setTheir("");
      setReason("");
      setSent(true);
    },
  );
  const theirShifts: RequestShift[] = d.swap_shifts.filter((s) => s.employee_id === cover);
  const ready =
    !!shift && !!reason.trim() && (kind === "leave" || !!cover) && (kind !== "swap" || !!their);
  const select = "h-9 w-full rounded-md border bg-background px-2 text-sm";
  return (
    <section className="space-y-3 rounded-xl border bg-card p-3 text-sm">
      <h3 className="font-semibold">Gửi yêu cầu</h3>
      <div className="flex flex-wrap gap-2">
        {(["leave", "cover", "swap"] as RequestKind[]).map((k) => (
          <Button
            key={k}
            size="sm"
            type="button"
            variant={kind === k ? "default" : "outline"}
            onClick={() => {
              setKind(k);
              setSent(false);
            }}
          >
            {KIND_LABEL[k]}
          </Button>
        ))}
      </div>
      {d.my_shifts.length === 0 ? (
        <p className="text-muted-foreground">
          Bạn không có ca nào còn hơn {d.lead_hours} tiếng nữa mới bắt đầu (trong 3 tuần tới).
        </p>
      ) : (
        <form
          className="grid gap-3 sm:grid-cols-2"
          onSubmit={(e) => {
            e.preventDefault();
            m.mutate({
              assignment: shift,
              kind,
              cover: kind === "leave" ? null : cover,
              cover_assignment: kind === "swap" ? their : null,
              reason,
            });
          }}
        >
          <div>
            <Label htmlFor="req-shift">Ca của bạn</Label>
            <select
              id="req-shift"
              className={select}
              value={shift}
              onChange={(e) => setShift(e.target.value)}
            >
              <option value="">Chọn ca…</option>
              {d.my_shifts.map((s) => (
                <option key={s.id} value={s.id}>
                  {shiftText(s)}
                </option>
              ))}
            </select>
          </div>
          {kind !== "leave" && (
            <div>
              <Label htmlFor="req-cover">{kind === "cover" ? "Nhờ ai làm hộ" : "Đổi với ai"}</Label>
              <select
                id="req-cover"
                className={select}
                value={cover}
                onChange={(e) => {
                  setCover(e.target.value);
                  setTheir("");
                }}
              >
                <option value="">Chọn người…</option>
                {d.colleagues.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
            </div>
          )}
          {kind === "swap" && cover && (
            <div>
              <Label htmlFor="req-their">Ca của người đó bạn nhận làm</Label>
              <select
                id="req-their"
                className={select}
                value={their}
                onChange={(e) => setTheir(e.target.value)}
              >
                <option value="">
                  {theirShifts.length ? "Chọn ca…" : "Người này không có ca nào đổi được"}
                </option>
                {theirShifts.map((s) => (
                  <option key={s.id} value={s.id}>
                    {shiftText(s)}
                  </option>
                ))}
              </select>
            </div>
          )}
          <div className="sm:col-span-2">
            <Label htmlFor="req-reason">Lý do (bắt buộc)</Label>
            <Input
              id="req-reason"
              maxLength={500}
              placeholder="Ví dụ: ốm, việc gia đình"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
          </div>
          <div className="flex flex-wrap items-center gap-2 sm:col-span-2">
            <Button size="sm" disabled={!ready || m.isPending}>
              Gửi yêu cầu
            </Button>
            {sent && !m.error && <span className="text-green-700">Đã gửi.</span>}
            {m.error && (
              <span role="alert" className="text-red-700">
                {m.error}
              </span>
            )}
          </div>
        </form>
      )}
    </section>
  );
}
