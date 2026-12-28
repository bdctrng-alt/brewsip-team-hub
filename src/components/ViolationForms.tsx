import { PersonName } from "@/components/PersonName";
import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import {
  saveRule,
  createViolation,
  decideViolation,
  explainViolation,
  getViolation,
  getRuleHistory,
  cancelViolationFn,
} from "@/lib/performance.functions";
import {
  canManageRule,
  canExplain,
  explainUntil,
  EXPLAIN_DAYS,
  type Rule,
  type Violation,
  vnDateTime,
} from "@/lib/performance";
import { can } from "@/lib/access";
import { useAuth } from "./AuthProvider";
import { useQuery } from "@tanstack/react-query";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";
import { formatDay } from "@/lib/employee-labels";
import { PointsBox, StatusBadge, statusLabels } from "./ViolationCard";
import { usePerformanceWrite, ViolationUpload, EvidenceButton } from "./PerformanceUI";
const selectClass = "h-10 w-full rounded-md border bg-background px-3 text-sm";
export function RuleForm({
  rule,
  store,
  onSaved,
}: {
  rule?: Rule;
  store: string | null;
  onSaved: () => void;
}) {
  const { access } = useAuth();
  const [name, setName] = useState(rule?.violation_name ?? "");
  const code = rule?.violation_code ?? "";
  const [category, setCategory] = useState(rule?.category ?? "");
  const [severity, setSeverity] = useState<"V1" | "V2" | "V3" | "V4">(rule?.severity ?? "V1");
  const [points, setPoints] = useState(rule?.point_deduction ?? 0);
  const [description, setDescription] = useState(rule?.description ?? "");
  const [active, setActive] = useState(rule?.active ?? true);
  const action = useServerFn(saveRule);
  const m = usePerformanceWrite(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    onSaved,
  );
  return (
    <form
      className="space-y-3 rounded-xl border bg-card p-5"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({
          ...(rule ? { id: rule.id, expected_updated_at: rule.updated_at } : {}),
          store_id: rule ? rule.store_id : store,
          violation_code: code,
          violation_name: name,
          category,
          severity,
          point_deduction: points,
          description,
          active,
        });
      }}
    >
      <h2 className="font-semibold">{rule ? "Sửa lỗi" : "Thêm lỗi"}</h2>
      <p className="text-xs text-muted-foreground">
        {(rule ? rule.store_id : store)
          ? "Chỉ áp dụng cho cửa hàng đang chọn."
          : "Áp dụng cho tất cả cửa hàng (chỉ Owner sửa được)."}{" "}
        Sửa ở đây không làm thay đổi các biên bản đã lập.
      </p>
      {rule && (
        <>
          <Label htmlFor="rule-code">Mã lỗi</Label>
          <Input id="rule-code" value={code} readOnly disabled />
        </>
      )}
      <Label htmlFor="rule-name">Tên lỗi</Label>
      <Input
        id="rule-name"
        value={name}
        onChange={(e) => setName(e.target.value)}
        required
        maxLength={200}
      />
      <Label htmlFor="rule-category">Nhóm (ví dụ: Giờ giấc, Vệ sinh)</Label>
      <Input id="rule-category" value={category} onChange={(e) => setCategory(e.target.value)} />
      <div className="grid grid-cols-2 gap-3">
        <div>
          <Label htmlFor="severity">Mức độ (V1 nhẹ nhất → V4 nặng nhất)</Label>
          <select
            id="severity"
            className={selectClass}
            value={severity}
            onChange={(e) => setSeverity(e.target.value as typeof severity)}
          >
            {["V1", "V2", "V3", "V4"].map((v) => (
              <option key={v}>{v}</option>
            ))}
          </select>
        </div>
        <div>
          <Label htmlFor="points">Điểm trừ</Label>
          <Input
            id="points"
            type="number"
            min={0}
            max={10000}
            value={points}
            onChange={(e) => setPoints(Number(e.target.value))}
          />
        </div>
      </div>
      <Label htmlFor="rule-description">Mô tả (không bắt buộc)</Label>
      <Textarea
        id="rule-description"
        value={description}
        onChange={(e) => setDescription(e.target.value)}
      />
      <label className="flex gap-2 text-sm">
        <input type="checkbox" checked={active} onChange={(e) => setActive(e.target.checked)} />
        Đang áp dụng
      </label>
      {m.error && <p role="alert">{m.error}</p>}
      <Button disabled={m.isPending || !canManageRule(access, rule ? rule.store_id : store)}>
        Lưu
      </Button>
    </form>
  );
}
export function ReportForm({
  store,
  rules,
  employees,
  reportable,
  onSaved,
}: {
  store: string;
  rules: Rule[];
  employees: { id: string; store_id: string; full_name: string }[];
  /** Cấp dưới không lập biên bản cho cấp trên: only these ids are offered (null = no filter). */
  reportable?: string[] | null;
  onSaved: (id: string) => void;
}) {
  const [employee, setEmployee] = useState("");
  const [rule, setRule] = useState("");
  const [date, setDate] = useState("");
  const [text, setText] = useState("");
  const person = employees.find((v) => v.id === employee);
  const picked = rules.find((v) => v.id === rule);
  const action = useServerFn(createViolation);
  const m = usePerformanceWrite(
    (data: Parameters<typeof action>[0]["data"]) => action({ data }),
    (r) => onSaved(r.id),
  );
  return (
    <form
      className="space-y-3 rounded-xl border bg-card p-5"
      onSubmit={(e) => {
        e.preventDefault();
        m.mutate({
          store_id: store,
          employee_id: employee,
          violation_rule_id: rule,
          incident_date: date,
          description: text,
        });
      }}
    >
      <h2 className="font-semibold">Lập biên bản</h2>
      <Label htmlFor="report-employee">Ai vi phạm?</Label>
      <select
        id="report-employee"
        className={selectClass}
        value={employee}
        onChange={(e) => setEmployee(e.target.value)}
        required
      >
        <option value="">Chọn nhân viên</option>
        {employees
          .filter((v) => v.store_id === store && (!reportable || reportable.includes(v.id)))
          .map((v) => (
            <option key={v.id} value={v.id}>
              {v.full_name}
            </option>
          ))}
      </select>
      <Label htmlFor="report-rule">Lỗi gì?</Label>
      <select
        id="report-rule"
        className={selectClass}
        value={rule}
        onChange={(e) => setRule(e.target.value)}
        required
      >
        <option value="">Chọn lỗi</option>
        {rules
          .filter((v) => v.active && !v.customer_fault && (!v.store_id || v.store_id === store))
          .map((v) => (
            <option key={v.id} value={v.id}>
              {v.violation_name} · trừ {v.point_deduction} điểm
            </option>
          ))}
      </select>
      <p className="text-xs text-muted-foreground">
        Thiếu topping, sai món, khách phản ánh: ghi ở mục “Lỗi với khách”.
      </p>
      {person && picked && (
        <p className="rounded-lg border border-amber-300 bg-amber-50 p-3 text-sm dark:border-amber-800 dark:bg-amber-950/40">
          <b>{person.full_name}</b> sẽ bị trừ <b>{picked.point_deduction} điểm</b> khi biên bản được
          duyệt.
        </p>
      )}
      <Label htmlFor="incident">Ngày xảy ra</Label>
      <Input
        id="incident"
        type="date"
        required
        value={date}
        onChange={(e) => setDate(e.target.value)}
      />
      <Label htmlFor="report-text">Chuyện gì đã xảy ra?</Label>
      <Textarea
        id="report-text"
        required
        value={text}
        maxLength={4000}
        onChange={(e) => setText(e.target.value)}
      />
      <p className="text-xs text-muted-foreground">
        Muốn thêm ảnh: lưu biên bản trước, rồi thêm ảnh ở phần chi tiết.
      </p>
      {m.error && <p role="alert">{m.error}</p>}
      <Button disabled={m.isPending}>Lưu biên bản</Button>
    </form>
  );
}
function eventLabel(type: string, to: string, reason?: string | null) {
  if (type === "reported") return "Lập biên bản";
  if (type === "explanation") return "Nhân viên gửi giải thích";
  if (type === "status" && to === "rejected" && reason?.startsWith("Hủy trừ điểm"))
    return "Đã hủy trừ điểm";
  if (to === "approved") return "Đã duyệt";
  if (to === "rejected") return "Đã từ chối";
  return statusLabels[to as keyof typeof statusLabels] ?? to;
}
function untilText(r: Pick<Violation, "status" | "approved_at">) {
  const u = explainUntil(r);
  return u instanceof Date ? vnDateTime(u) : "";
}
export function ViolationDetail({
  id,
  own: ownProp,
  ownIds = [],
  name,
  onClose,
}: {
  id: string;
  own: boolean;
  /** The viewer's own employee ids, for a record opened from a link (not in the list page). */
  ownIds?: string[];
  /** Violator name already shown in the list, used if the profile itself is not visible. */
  name?: string | undefined;
  onClose: () => void;
}) {
  const { access } = useAuth();
  const fetch = useServerFn(getViolation);
  const query = useQuery({
    queryKey: ["v1-violation", access?.userId, id],
    queryFn: () => fetch({ data: { id } }),
    retry: false,
  });
  const [text, setText] = useState("");
  const decision = useServerFn(decideViolation);
  const explanation = useServerFn(explainViolation);
  const d = usePerformanceWrite((data: Parameters<typeof decision>[0]["data"]) =>
    decision({ data }),
  );
  const x = usePerformanceWrite(
    (data: { id: string; text: string; expected_updated_at: string }) => explanation({ data }),
    () => setText(""),
  );
  const [note, setNote] = useState("");
  const cancel = useServerFn(cancelViolationFn);
  const c = usePerformanceWrite(
    (data: { id: string; reason: string; expected_updated_at: string }) => cancel({ data }),
    () => setNote(""),
  );
  const r = query.data?.record;
  const v = query.data?.violator;
  const own = ownProp || (!!r && ownIds.includes(r.employee_id));
  // Nobody but the Owner approves a report they wrote themselves or one about themselves.
  const approver =
    !!r &&
    (!own || !!access?.owner) &&
    can(access, "violations.approve", r.store_id) &&
    (r.reported_by !== access?.userId || !!access?.owner);
  // SQL 42: an approved record the violator has explained can be cancelled ("Hủy trừ điểm").
  const canCancel =
    !!r &&
    r.status === "approved" &&
    !!r.employee_explanation &&
    !own &&
    can(access, "violations.approve", r.store_id) &&
    (r.reported_by !== access?.userId || !!access?.owner);
  return (
    <section className="space-y-4 rounded-xl border bg-card p-5" aria-label="Chi tiết biên bản">
      <div className="flex justify-between gap-2">
        <h2 className="font-semibold">Chi tiết biên bản</h2>
        <Button variant="ghost" size="sm" onClick={onClose}>
          Đóng
        </Button>
      </div>
      {query.isPending && <p role="status">Đang tải biên bản…</p>}
      {query.error && <p role="alert">{query.error.message}</p>}
      {r && (
        <>
          <div className="flex items-start justify-between gap-3" aria-label="Người vi phạm">
            <div className="min-w-0 flex-1 space-y-1">
              <p className="text-xs text-muted-foreground">Người vi phạm</p>
              <h3 className="break-words text-xl font-bold leading-snug">
                {v?.full_name ?? name ?? "Không hiển thị tên"}
                {own && " (bạn)"}
              </h3>
              <p className="text-sm text-muted-foreground">
                {[
                  v?.employee_code,
                  v?.position,
                  access?.stores.find((s) => s.id === r.store_id)?.store_name,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </p>
              <StatusBadge status={r.status} />
            </div>
            <PointsBox large points={r.rule_snapshot?.point_deduction} status={r.status} />
          </div>
          {r.status !== "approved" && (
            <p className="text-sm text-muted-foreground">
              {r.status === "pending"
                ? "Chỉ trừ điểm khi biên bản được duyệt."
                : "Biên bản này không bị trừ điểm."}
            </p>
          )}
          <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 border-y py-3 text-sm">
            <dt className="text-muted-foreground">Lỗi</dt>
            <dd className="font-semibold">{r.rule_snapshot?.violation_name ?? "Vi phạm"}</dd>
            <dt className="text-muted-foreground">Ngày xảy ra</dt>
            <dd>{formatDay(r.incident_date)}</dd>
            <dt className="text-muted-foreground">Người lập</dt>
            <dd>
              <PersonName id={r.reported_by} />
            </dd>
            <dt className="text-muted-foreground">Nội dung</dt>
            <dd className="whitespace-pre-wrap break-words">{r.description}</dd>
          </dl>
          <div className="rounded-lg border p-3 text-sm" aria-label="Giải trình của nhân viên">
            <p className="font-medium">Giải trình của nhân viên</p>
            <p className="whitespace-pre-wrap">{r.employee_explanation ?? "Chưa có"}</p>
          </div>
          {own && canExplain(r) && (
            <div className="space-y-2 rounded-lg border border-amber-300 bg-amber-50 p-3 dark:bg-amber-950/30">
              <Label htmlFor="explain-text">
                {r.employee_explanation ? "Sửa lời giải thích của bạn" : "Bạn giải thích lý do"}
              </Label>
              <p className="text-xs text-muted-foreground">
                {r.status === "pending"
                  ? "Quản lý sẽ đọc lời giải thích trước khi duyệt."
                  : `Biên bản đã duyệt và đã trừ điểm. Bạn còn giải trình được đến ${untilText(r)}. Nếu lý do hợp lý, quản lý có thể hủy trừ điểm.`}
              </p>
              <Textarea
                id="explain-text"
                value={text}
                maxLength={4000}
                onChange={(e) => setText(e.target.value)}
              />
              <Button
                disabled={x.isPending || !text.trim()}
                onClick={() => x.mutate({ id, text, expected_updated_at: r.updated_at })}
              >
                Gửi lời giải thích
              </Button>
            </div>
          )}
          {own && r.status === "approved" && !canExplain(r) && (
            <p className="text-xs text-muted-foreground">
              Đã quá {EXPLAIN_DAYS} ngày kể từ khi duyệt nên không gửi giải trình được nữa.
            </p>
          )}
          {r.status === "pending" && approver && (
            <div className="space-y-2">
              <Label htmlFor="detail-text">Ghi chú khi duyệt hoặc từ chối</Label>
              <Textarea
                id="detail-text"
                value={note}
                maxLength={4000}
                onChange={(e) => setNote(e.target.value)}
              />
              <div className="flex gap-2">
                <Button
                  disabled={d.isPending || !note.trim()}
                  onClick={() =>
                    d.mutate({
                      id,
                      status: "approved",
                      reason: note,
                      expected_updated_at: r.updated_at,
                    })
                  }
                >
                  Duyệt
                </Button>
                <Button
                  variant="outline"
                  disabled={d.isPending || !note.trim()}
                  onClick={() =>
                    d.mutate({
                      id,
                      status: "rejected",
                      reason: note,
                      expected_updated_at: r.updated_at,
                    })
                  }
                >
                  Từ chối
                </Button>
              </div>
            </div>
          )}
          {canCancel && (
            <div className="space-y-2 rounded-lg border p-3">
              <Label htmlFor="cancel-text">Hủy trừ điểm</Label>
              <p className="text-xs text-muted-foreground">
                Nếu lời giải trình hợp lý, bấm Hủy trừ điểm. Biên bản chuyển sang &quot;Đã từ
                chối&quot; và không còn trừ điểm. Ghi chú thêm không bắt buộc.
              </p>
              <Textarea
                id="cancel-text"
                placeholder="Ghi chú (không bắt buộc)"
                value={note}
                maxLength={1000}
                onChange={(e) => setNote(e.target.value)}
              />
              <Button
                variant="outline"
                disabled={c.isPending}
                onClick={() => c.mutate({ id, reason: note, expected_updated_at: r.updated_at })}
              >
                Hủy trừ điểm
              </Button>
            </div>
          )}
          {(d.error || x.error || c.error) && <p role="alert">{d.error || x.error || c.error}</p>}
          {r.status === "pending" &&
            (own ||
              r.reported_by === access?.userId ||
              can(access, "violations.approve", r.store_id)) && <ViolationUpload id={id} />}
          <div className="space-y-2">
            {query.data?.evidence.map((e) => (
              <EvidenceButton key={e.id} id={e.id} />
            ))}
          </div>
          <h3 className="font-semibold">Diễn biến</h3>
          <ol className="space-y-2 text-sm">
            {query.data?.events.map((e) => (
              <li key={e.id} className="border-l-2 pl-3">
                <p>{eventLabel(e.event_type, e.to_status, e.reason)}</p>
                <p className="text-xs text-muted-foreground">
                  <PersonName id={e.actor_id} /> · {new Date(e.created_at).toLocaleString("vi-VN")}
                </p>
                {(e.event_type === "explanation" ? e.explanation : e.reason || e.explanation) && (
                  <p className="whitespace-pre-wrap">
                    {e.event_type === "explanation" ? e.explanation : e.reason || e.explanation}
                  </p>
                )}
              </li>
            ))}
          </ol>
          <p className="text-xs text-muted-foreground">
            Biên bản không sửa, không xóa được. Nhân viên giải trình được trong {EXPLAIN_DAYS} ngày
            sau khi duyệt; quản lý có thể hủy trừ điểm nếu lý do hợp lý.
          </p>
        </>
      )}
    </section>
  );
}
export function RuleHistory({ id }: { id: string }) {
  const { access } = useAuth();
  const [page, setPage] = useState(1);
  const fetch = useServerFn(getRuleHistory);
  const q = useQuery({
    queryKey: ["v1-violations", "rule-history", access?.userId, id, page],
    queryFn: () => fetch({ data: { id, page } }),
    retry: false,
  });
  return (
    <section className="space-y-2 rounded-xl border p-4" aria-label="Lịch sử quy tắc">
      <h2 className="font-semibold">Các lần sửa</h2>
      {q.isPending && <p role="status">Đang tải…</p>}
      {q.error && <p role="alert">{q.error.message}</p>}
      {q.data?.versions.map((v) => (
        <article key={v.id} className="border-b pb-2 text-sm">
          <p>
            {v.snapshot.violation_name} · mức {v.snapshot.severity} · trừ{" "}
            {v.snapshot.point_deduction} điểm · {v.snapshot.active ? "Đang dùng" : "Ngừng dùng"}
          </p>
          <p className="text-xs text-muted-foreground">
            <PersonName id={v.actor_id} /> · {new Date(v.created_at).toLocaleString("vi-VN")}
          </p>
        </article>
      ))}
      {q.data && !q.data.versions.length && <p className="text-sm">Chưa có lần sửa nào.</p>}
      <div className="flex gap-2">
        <Button
          size="sm"
          variant="outline"
          disabled={page === 1}
          onClick={() => setPage((p) => p - 1)}
        >
          Trang trước
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={page * 20 >= (q.data?.count ?? 0)}
          onClick={() => setPage((p) => p + 1)}
        >
          Trang sau
        </Button>
      </div>
    </section>
  );
}
