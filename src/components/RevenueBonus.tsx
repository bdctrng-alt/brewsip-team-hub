import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useAuth } from "./AuthProvider";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import {
  decideBonusSplit,
  decideRevenueTarget,
  getRevenueMonth,
  saveBonusSplit,
  setRevenueActual,
  setRevenueTarget,
} from "@/lib/revenue.functions";
import {
  BIRTHDAY_BONUS,
  dots,
  splitStatusLabel,
  targetStatusLabel,
  vnd,
  type StoreMonth,
  type Tier,
} from "@/lib/revenue";

function useWrite<T>(action: (d: T) => Promise<unknown>, onDone?: () => void) {
  const client = useQueryClient();
  const [error, setError] = useState("");
  const m = useMutation({
    mutationFn: async (d: T) => {
      try {
        await action(d);
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được dữ liệu.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await client.invalidateQueries({ queryKey: ["v1-revenue"] });
      onDone?.();
    },
  });
  return { run: m.mutate, pending: m.isPending, error };
}
const toNumber = (v: string) => Number(v.replace(/[^\d]/g, "") || 0);
const Err = ({ text }: { text: string }) =>
  text ? (
    <p role="alert" className="text-sm text-destructive">
      {text}
    </p>
  ) : null;

export function RevenueBonus({ month, store }: { month: string; store: string }) {
  const { access } = useAuth();
  const fetch = useServerFn(getRevenueMonth);
  const data = { month, ...(store && store !== "all" ? { store } : {}) };
  const query = useQuery({
    queryKey: ["v1-revenue", access?.userId, data],
    queryFn: () => fetch({ data }),
    enabled: !!access,
    retry: false,
  });
  return (
    <section aria-label="KPI doanh thu và thưởng" className="mb-8 space-y-4">
      <div>
        <h2 className="text-lg font-semibold">Doanh thu & thưởng tháng {month}</h2>
        <p className="text-sm text-muted-foreground">
          Partner hoặc Quản lý đề xuất chỉ tiêu và các mốc thưởng; Owner (hoặc Operating Partner
          được ủy quyền) duyệt. Cuối tháng Quản lý nhập doanh thu thực tế và chia quỹ thưởng của mốc
          đạt được, rồi gửi duyệt. Không ai tự duyệt đề xuất của chính mình.
        </p>
      </div>
      {query.isPending && <p role="status">Đang tải…</p>}
      {query.error && <Err text={query.error.message} />}
      {query.data?.length === 0 && (
        <p className="rounded-xl border p-6 text-center text-muted-foreground">
          Bạn chưa có quyền xem KPI doanh thu của cửa hàng nào.
        </p>
      )}
      {query.data?.map((s) => (
        <StoreCard
          key={`${s.store_id}-${month}-${s.kpi?.id ?? "new"}-${s.kpi?.split_status ?? ""}-${s.kpi?.actual_revenue ?? ""}`}
          s={s}
          month={month}
          owner={!!access?.owner}
          me={access?.userId ?? ""}
        />
      ))}
    </section>
  );
}

function StoreCard({
  s,
  month,
  owner,
  me,
}: {
  s: StoreMonth;
  month: string;
  owner: boolean;
  me: string;
}) {
  const k = s.kpi;
  const [editing, setEditing] = useState(false);
  if (s.view === "self") return <OwnBonus s={s} />;
  const locked = k && (k.split_status === "submitted" || k.split_status === "approved");
  const canEditTarget = s.can_set && !locked && (!k || k.target_status !== "approved" || owner);
  return (
    <article className="space-y-4 rounded-xl border bg-card p-5">
      <header className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-semibold">{s.store_name}</h3>
        {k && (
          <span className="text-sm text-muted-foreground">
            Chỉ tiêu: {targetStatusLabel[k.target_status]} · Thưởng:{" "}
            {splitStatusLabel[k.split_status]}
          </span>
        )}
      </header>
      <BirthdayBonus s={s} />
      {!k && !editing && (
        <p className="text-sm text-muted-foreground">Chưa có chỉ tiêu doanh thu tháng này.</p>
      )}
      {k && !editing && (
        <div className="space-y-2 text-sm">
          <p>
            Chỉ tiêu: <strong>{vnd(k.target_revenue)}</strong>
          </p>
          <TierTable tiers={k.tiers} target={k.target_revenue} reached={k.reached?.tier ?? null} />
          {k.target_note && (
            <p className="text-muted-foreground">Ghi chú người duyệt: {k.target_note}</p>
          )}
        </div>
      )}
      {canEditTarget && !editing && (
        <Button variant="outline" onClick={() => setEditing(true)}>
          {k ? "Sửa chỉ tiêu" : "Đặt chỉ tiêu tháng"}
        </Button>
      )}
      {editing && (
        <TargetForm
          store={s.store_id}
          month={month}
          initial={k ? { target: k.target_revenue, tiers: k.tiers } : null}
          owner={owner}
          onDone={() => setEditing(false)}
        />
      )}
      {k &&
        s.can_approve &&
        (owner || k.set_by !== me) &&
        k.target_status === "pending" &&
        !editing && (
          <Decision kind="target" id={k.id} approveLabel="Duyệt chỉ tiêu" rejectLabel="Từ chối" />
        )}
      {k && s.view !== "leader" && k.target_status === "approved" && <ActualBlock s={s} />}
      {k && s.view === "leader" && k.reached && (
        <p className="text-sm">
          Cửa hàng đạt {k.reached.percent_achieved}% chỉ tiêu
          {k.reached.tier ? ` · mốc ${k.reached.tier.percent}%` : ""}.
        </p>
      )}
      {k && s.view !== "leader" && k.actual_revenue !== null && k.target_status === "approved" && (
        <SplitBlock s={s} approver={!!s.can_approve && (owner || k.split_by !== me)} />
      )}
    </article>
  );
}

function TierTable({
  tiers,
  target,
  reached,
}: {
  tiers: Tier[];
  target: number;
  reached: Tier | null;
}) {
  return (
    <table className="w-full max-w-md text-sm">
      <thead>
        <tr className="text-left text-muted-foreground">
          <th className="py-1">Mốc</th>
          <th>Doanh thu cần đạt</th>
          <th>Quỹ thưởng cửa hàng</th>
        </tr>
      </thead>
      <tbody>
        {tiers.map((t) => (
          <tr
            key={t.percent}
            className={reached?.percent === t.percent ? "font-semibold text-primary" : ""}
          >
            <td className="py-1">{t.percent}%</td>
            <td>{vnd(Math.ceil((target * t.percent) / 100))}</td>
            <td>{vnd(t.pool)}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

function TargetForm({
  store,
  month,
  initial,
  owner,
  onDone,
}: {
  store: string;
  month: string;
  initial: { target: number; tiers: Tier[] } | null;
  owner: boolean;
  onDone: () => void;
}) {
  const [target, setTarget] = useState(initial ? String(initial.target) : "");
  const [tiers, setTiers] = useState(
    (
      initial?.tiers ?? [
        { percent: 90, pool: 0 },
        { percent: 100, pool: 0 },
        { percent: 120, pool: 0 },
      ]
    ).map((t) => ({ percent: String(t.percent), pool: String(t.pool) })),
  );
  const action = useServerFn(setRevenueTarget);
  const w = useWrite((d: Parameters<typeof action>[0]["data"]) => action({ data: d }), onDone);
  return (
    <form
      className="space-y-3 rounded-lg border p-4"
      onSubmit={(e) => {
        e.preventDefault();
        w.run({
          store,
          month,
          target: toNumber(target),
          tiers: tiers.map((t) => ({ percent: Number(t.percent), pool: toNumber(t.pool) })),
        });
      }}
    >
      <Label htmlFor={`target-${store}`}>Chỉ tiêu doanh thu tháng (đồng)</Label>
      <Input
        id={`target-${store}`}
        inputMode="numeric"
        required
        value={dots(target)}
        onChange={(e) => setTarget(e.target.value)}
        placeholder="Ví dụ 300.000.000"
      />
      <p className="text-sm font-medium">Các mốc thưởng</p>
      {tiers.map((t, i) => (
        <div key={i} className="grid grid-cols-[1fr_2fr_auto] items-end gap-2">
          <div>
            <Label htmlFor={`tier-p-${store}-${i}`}>Đạt (%)</Label>
            <Input
              id={`tier-p-${store}-${i}`}
              inputMode="decimal"
              value={t.percent}
              onChange={(e) =>
                setTiers(tiers.map((x, j) => (j === i ? { ...x, percent: e.target.value } : x)))
              }
            />
          </div>
          <div>
            <Label htmlFor={`tier-v-${store}-${i}`}>Quỹ thưởng (đồng)</Label>
            <Input
              id={`tier-v-${store}-${i}`}
              inputMode="numeric"
              value={dots(t.pool)}
              onChange={(e) =>
                setTiers(tiers.map((x, j) => (j === i ? { ...x, pool: e.target.value } : x)))
              }
            />
          </div>
          <Button
            type="button"
            variant="ghost"
            disabled={tiers.length <= 1}
            onClick={() => setTiers(tiers.filter((_, j) => j !== i))}
          >
            Xóa
          </Button>
        </div>
      ))}
      <Button
        type="button"
        variant="outline"
        disabled={tiers.length >= 10}
        onClick={() => setTiers([...tiers, { percent: "", pool: "" }])}
      >
        Thêm mốc
      </Button>
      <Err text={w.error} />
      <div className="flex gap-2">
        <Button type="submit" disabled={w.pending}>
          {owner ? "Lưu chỉ tiêu" : "Gửi duyệt"}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Hủy
        </Button>
      </div>
    </form>
  );
}

function Decision({
  kind,
  id,
  approveLabel,
  rejectLabel,
}: {
  kind: "target" | "split";
  id: string;
  approveLabel: string;
  rejectLabel: string;
}) {
  const [note, setNote] = useState("");
  const target = useServerFn(decideRevenueTarget);
  const split = useServerFn(decideBonusSplit);
  const action = kind === "target" ? target : split;
  const w = useWrite((d: { id: string; approve: boolean; note: string }) => action({ data: d }));
  return (
    <div className="space-y-2 rounded-lg bg-muted p-3">
      <Label htmlFor={`note-${kind}-${id}`}>
        Ghi chú (bắt buộc khi {rejectLabel.toLowerCase()})
      </Label>
      <Input id={`note-${kind}-${id}`} value={note} onChange={(e) => setNote(e.target.value)} />
      <Err text={w.error} />
      <div className="flex gap-2">
        <Button disabled={w.pending} onClick={() => w.run({ id, approve: true, note })}>
          {approveLabel}
        </Button>
        <Button
          variant="outline"
          disabled={w.pending}
          onClick={() => w.run({ id, approve: false, note })}
        >
          {rejectLabel}
        </Button>
      </div>
    </div>
  );
}

function ActualBlock({ s }: { s: StoreMonth }) {
  const k = s.kpi!;
  const [value, setValue] = useState(k.actual_revenue === null ? "" : String(k.actual_revenue));
  const action = useServerFn(setRevenueActual);
  const w = useWrite((d: { id: string; actual: number }) => action({ data: d }));
  const editable = s.can_split && (k.split_status === "none" || k.split_status === "draft");
  return (
    <div className="space-y-2 text-sm">
      {k.reached && (
        <p>
          Doanh thu thực tế: <strong>{vnd(k.actual_revenue)}</strong> · đạt{" "}
          <strong>{k.reached.percent_achieved}%</strong> ·{" "}
          {k.reached.tier ? (
            <>
              mốc {k.reached.tier.percent}%, quỹ thưởng <strong>{vnd(k.reached.pool)}</strong>
            </>
          ) : (
            "chưa đạt mốc thưởng nào"
          )}
        </p>
      )}
      {editable && (
        <form
          className="flex flex-wrap items-end gap-2"
          onSubmit={(e) => {
            e.preventDefault();
            w.run({ id: k.id, actual: toNumber(value) });
          }}
        >
          <div>
            <Label htmlFor={`actual-${k.id}`}>Doanh thu thực tế (đồng)</Label>
            <Input
              id={`actual-${k.id}`}
              inputMode="numeric"
              required
              value={dots(value)}
              onChange={(e) => setValue(e.target.value)}
            />
          </div>
          <Button type="submit" variant="outline" disabled={w.pending}>
            Lưu doanh thu
          </Button>
          <Err text={w.error} />
        </form>
      )}
    </div>
  );
}

function SplitBlock({ s, approver }: { s: StoreMonth; approver: boolean }) {
  const k = s.kpi!;
  const pool = k.reached?.pool ?? 0;
  const editable = s.can_split && (k.split_status === "none" || k.split_status === "draft");
  const initial = new Map(s.shares.map((x) => [x.employee_id, x]));
  const [rows, setRows] = useState(
    s.staff.map((e) => ({
      employee_id: e.employee_id,
      name: e.full_name,
      position: e.position,
      birthday: !!e.birthday,
      amount: String(initial.get(e.employee_id)?.amount ?? ""),
      note: initial.get(e.employee_id)?.note ?? "",
    })),
  );
  const action = useServerFn(saveBonusSplit);
  const w = useWrite((d: Parameters<typeof action>[0]["data"]) => action({ data: d }));
  const total = rows.reduce((sum, r) => sum + toNumber(r.amount), 0);
  if (!editable)
    return (
      <div className="space-y-2 text-sm">
        <p className="font-medium">Bảng chia thưởng · {splitStatusLabel[k.split_status]}</p>
        {k.split_note && (
          <p className="text-muted-foreground">Ghi chú người duyệt: {k.split_note}</p>
        )}
        <ul className="space-y-1">
          {s.shares.map((x) => (
            <li key={x.employee_id} className="flex justify-between gap-4">
              <span>{x.employee_name}</span>
              <span>{vnd(x.amount)}</span>
            </li>
          ))}
        </ul>
        {approver && k.split_status === "submitted" && (
          <Decision kind="split" id={k.id} approveLabel="Duyệt chia thưởng" rejectLabel="Trả lại" />
        )}
      </div>
    );
  const save = (submit: boolean) =>
    w.run({
      id: k.id,
      submit,
      shares: rows
        .filter((r) => toNumber(r.amount) > 0)
        .map((r) => ({ employee_id: r.employee_id, amount: toNumber(r.amount), note: r.note })),
    });
  return (
    <div className="space-y-3 text-sm">
      <p className="font-medium">
        Chia quỹ thưởng {vnd(pool)} · đã chia {vnd(total)} · còn lại {vnd(pool - total)}
      </p>
      {k.split_note && <p className="text-muted-foreground">Người duyệt trả lại: {k.split_note}</p>}
      {rows.length === 0 && (
        <p className="text-muted-foreground">Cửa hàng chưa có nhân viên đang làm.</p>
      )}
      {rows.map((r, i) => (
        <div key={r.employee_id} className="grid grid-cols-[2fr_1fr_2fr] items-center gap-2">
          <span>
            {r.name}
            {r.position ? <span className="text-muted-foreground"> · {r.position}</span> : null}
            {r.birthday ? (
              <span className="text-muted-foreground"> · +{vnd(BIRTHDAY_BONUS)} sinh nhật</span>
            ) : null}
          </span>
          <Input
            aria-label={`Thưởng ${r.name}`}
            inputMode="numeric"
            placeholder="0"
            value={dots(r.amount)}
            onChange={(e) =>
              setRows(rows.map((x, j) => (j === i ? { ...x, amount: e.target.value } : x)))
            }
          />
          <Input
            aria-label={`Ghi chú ${r.name}`}
            placeholder="Ghi chú"
            value={r.note}
            onChange={(e) =>
              setRows(rows.map((x, j) => (j === i ? { ...x, note: e.target.value } : x)))
            }
          />
        </div>
      ))}
      {total > pool && <p className="text-destructive">Tổng chia vượt quỹ thưởng.</p>}
      <Err text={w.error} />
      <div className="flex gap-2">
        <Button variant="outline" disabled={w.pending} onClick={() => save(false)}>
          Lưu nháp
        </Button>
        <Button disabled={w.pending || total > pool} onClick={() => save(true)}>
          Gửi duyệt
        </Button>
      </div>
    </div>
  );
}

/** Nhân viên: only their own approved revenue bonus and birthday bonus, never other people's. */
function OwnBonus({ s }: { s: StoreMonth }) {
  const mine = s.shares[0];
  const birthday = s.staff.some((e) => e.birthday);
  return (
    <article className="space-y-2 rounded-xl border bg-card p-5 text-sm">
      <h3 className="font-semibold">{s.store_name} · Thưởng của bạn</h3>
      <p>
        Thưởng doanh thu:{" "}
        <strong>{mine ? vnd(mine.amount) : "Chưa có (chờ chia và duyệt cuối tháng)"}</strong>
      </p>
      {mine?.note && <p className="text-muted-foreground">Ghi chú: {mine.note}</p>}
      {birthday && (
        <p>
          Thưởng sinh nhật: <strong>{vnd(BIRTHDAY_BONUS)}</strong>
        </p>
      )}
    </article>
  );
}

function BirthdayBonus({ s }: { s: StoreMonth }) {
  const people = s.staff.filter((e) => e.birthday);
  if (!people.length) return null;
  return (
    <div className="rounded-lg bg-muted p-3 text-sm">
      <p className="font-medium">
        Thưởng sinh nhật tháng này: {vnd(BIRTHDAY_BONUS)} mỗi người · tổng{" "}
        {vnd(BIRTHDAY_BONUS * people.length)}
      </p>
      <ul className="mt-1 list-disc pl-5">
        {people.map((e) => (
          <li key={e.employee_id}>
            {e.full_name}
            {e.birth_day ? ` (ngày ${e.birth_day})` : ""}
          </li>
        ))}
      </ul>
      <p className="mt-1 text-xs text-muted-foreground">
        Tính riêng, không trừ vào quỹ thưởng doanh thu.
      </p>
    </div>
  );
}
