import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { formatDay } from "@/lib/employee-labels";
import { saveTrial } from "@/lib/raise.functions";
import { dots } from "@/lib/revenue";
import {
  TRIAL_FIXED,
  TRIAL_PERCENT,
  TRIAL_SESSIONS,
  trialRate,
  trialText,
  type Trial,
  type TrialMode,
  type TrialValues,
} from "@/lib/trial";
import { formatVnd } from "@/lib/raise";
import { ConfirmButton } from "./ConfirmButton";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";

const digits = (s: string) => Number(s.replace(/\D/g, "") || 0);

/** The trial fields as typed, and as numbers to send. Both amounts are kept, so switching back loses nothing. */
export function useTrialFields(t?: Trial | null) {
  const [sessions, setSessions] = useState(String(t?.sessions ?? TRIAL_SESSIONS));
  const [mode, setMode] = useState<TrialMode>(t?.mode ?? "fixed");
  const [fixed, setFixed] = useState(dots(String(t?.mode === "fixed" ? t.amount : TRIAL_FIXED)));
  const [percent, setPercent] = useState(String(t?.mode === "percent" ? t.amount : TRIAL_PERCENT));
  const values: TrialValues = {
    sessions: digits(sessions),
    mode,
    amount: digits(mode === "fixed" ? fixed : percent),
  };
  return {
    values,
    sessions,
    setSessions,
    mode,
    setMode,
    fixed,
    setFixed,
    percent,
    setPercent,
  };
}

export function TrialFields({
  id,
  f,
  hourly,
}: {
  id: string;
  f: ReturnType<typeof useTrialFields>;
  hourly: number | null;
}) {
  const rate = trialRate(f.values, hourly);
  return (
    <div className="space-y-3">
      <div>
        <Label htmlFor={`trial-n-${id}`}>Số buổi thử việc</Label>
        <Input
          id={`trial-n-${id}`}
          inputMode="numeric"
          className="w-24"
          value={f.sessions}
          onChange={(e) => f.setSessions(e.target.value.replace(/\D/g, "").slice(0, 2))}
        />
      </div>
      <fieldset className="space-y-2 text-sm">
        <legend className="mb-1 font-medium">Lương trong thời gian thử việc</legend>
        <div className="flex flex-wrap items-center gap-2">
          <label className="flex items-center gap-2">
            <input
              type="radio"
              name={`trial-m-${id}`}
              checked={f.mode === "fixed"}
              onChange={() => f.setMode("fixed")}
            />
            Số tiền mỗi giờ
          </label>
          <Input
            aria-label="Lương thử việc mỗi giờ (đ)"
            inputMode="numeric"
            className="w-28"
            value={f.fixed}
            onFocus={() => f.setMode("fixed")}
            onChange={(e) => f.setFixed(dots(e.target.value))}
          />
          đ
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <label className="flex items-center gap-2">
            <input
              type="radio"
              name={`trial-m-${id}`}
              checked={f.mode === "percent"}
              onChange={() => f.setMode("percent")}
            />
            Phần trăm lương giờ
          </label>
          <Input
            aria-label="Phần trăm lương giờ"
            inputMode="numeric"
            className="w-20"
            value={f.percent}
            onFocus={() => f.setMode("percent")}
            onChange={(e) => f.setPercent(e.target.value.replace(/\D/g, "").slice(0, 3))}
          />
          %
        </div>
      </fieldset>
      <p className="text-xs text-muted-foreground">
        {rate && hourly
          ? `${f.values.sessions} buổi đầu tính ${formatVnd(rate)}/giờ, sau đó tự chuyển sang ${formatVnd(hourly)}/giờ. `
          : ""}
        Một buổi là một ngày có giờ công, làm 2 ca trong một ngày vẫn là 1 buổi.
      </p>
    </div>
  );
}

/** Shows the trial on the profile; Owner / Operating Partner / Partner may set, change or stop it. */
export function TrialSection({
  employeeId,
  trial,
  hourly,
  canEdit,
}: {
  employeeId: string;
  trial: Trial | null;
  hourly: number | null;
  canEdit: boolean;
}) {
  const [editing, setEditing] = useState(false);
  const [error, setError] = useState("");
  const save = useServerFn(saveTrial);
  const client = useQueryClient();
  const m = useMutation({
    mutationFn: async (data: Parameters<typeof save>[0]["data"]) => {
      try {
        await save({ data });
        return "";
      } catch (e) {
        return e instanceof Error ? e.message : "Không lưu được lương thử việc.";
      }
    },
    onSuccess: async (err) => {
      setError(err);
      if (err) return;
      await Promise.all(
        ["v1-compensation", "v1-payroll", "v1-my-pay"].map((k) =>
          client.invalidateQueries({ queryKey: [k] }),
        ),
      );
      setEditing(false);
    },
  });
  // Someone without hourly pay has nothing the trial could change.
  if (!trial && (!canEdit || !hourly)) return null;
  return (
    <div className="space-y-2 rounded-lg border p-3 text-sm" aria-label="Thử việc" role="group">
      {trial && (
        <p>
          <strong>{trial.active ? "Đang thử việc" : "Đã xong thử việc"}</strong>
          {`: ${trialText(trial, hourly)} · đã làm ${trial.done}/${trial.sessions} buổi`}
          {trial.active
            ? ". Đủ số buổi app tự tính lương chính thức."
            : trial.ended_on
              ? ` · kết thúc sớm, lương chính thức từ ${formatDay(trial.ended_on)}`
              : trial.last_day
                ? ` · buổi cuối ngày ${formatDay(trial.last_day)}`
                : ""}
        </p>
      )}
      {error && <p role="alert">{error}</p>}
      {canEdit && editing ? (
        <TrialForm
          employeeId={employeeId}
          trial={trial}
          hourly={hourly}
          busy={m.isPending}
          onSave={(values, from_date) =>
            m.mutate({ action: "set", employee_id: employeeId, trial: values, from_date })
          }
          onCancel={() => {
            setError("");
            setEditing(false);
          }}
        />
      ) : (
        canEdit && (
          <div className="flex flex-wrap gap-2">
            <Button variant="outline" size="sm" onClick={() => setEditing(true)}>
              {trial ? "Sửa lương thử việc" : "Đặt lương thử việc"}
            </Button>
            {trial?.active && (
              <ConfirmButton
                label="Kết thúc thử việc"
                title="Kết thúc thử việc từ hôm nay?"
                size="sm"
                variant="outline"
                disabled={m.isPending}
                onConfirm={() => m.mutate({ action: "end", employee_id: employeeId })}
              >
                <p>
                  Từ hôm nay tính lương chính thức. Các buổi đã làm trước đó vẫn tính lương thử
                  việc.
                </p>
              </ConfirmButton>
            )}
            {trial && (
              <ConfirmButton
                label="Bỏ lương thử việc"
                title="Bỏ lương thử việc của người này?"
                size="sm"
                variant="ghost"
                disabled={m.isPending}
                onConfirm={() => m.mutate({ action: "remove", employee_id: employeeId })}
              >
                <p>
                  Dùng khi đặt nhầm. Các buổi đã làm cũng được tính lại theo lương chính thức, trừ
                  bảng lương đã gửi duyệt hoặc đã chốt.
                </p>
              </ConfirmButton>
            )}
          </div>
        )
      )}
    </div>
  );
}

function TrialForm({
  employeeId,
  trial,
  hourly,
  busy,
  onSave,
  onCancel,
}: {
  employeeId: string;
  trial: Trial | null;
  hourly: number | null;
  busy: boolean;
  onSave: (v: TrialValues, from: string) => void;
  onCancel: () => void;
}) {
  const f = useTrialFields(trial);
  const [from, setFrom] = useState(trial?.from_date ?? "");
  return (
    <form
      className="space-y-3"
      onSubmit={(e) => {
        e.preventDefault();
        onSave(f.values, from);
      }}
    >
      <TrialFields id={employeeId} f={f} hourly={hourly} />
      <div>
        <Label htmlFor={`trial-d-${employeeId}`}>
          Đếm buổi từ ngày (trống = từ buổi làm đầu tiên)
        </Label>
        <Input
          id={`trial-d-${employeeId}`}
          type="date"
          value={from}
          onChange={(e) => setFrom(e.target.value)}
        />
      </div>
      <div className="flex gap-2">
        <Button type="submit" size="sm" disabled={busy || !f.values.sessions || !f.values.amount}>
          Lưu lương thử việc
        </Button>
        <Button type="button" size="sm" variant="ghost" onClick={onCancel}>
          Hủy
        </Button>
      </div>
    </form>
  );
}
