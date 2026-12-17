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
} from "@/lib/performance.functions";
import { canManageRule, type Rule } from "@/lib/performance";
import { can } from "@/lib/access";
import { useAuth } from "./AuthProvider";
import { useQuery } from "@tanstack/react-query";
import { Button } from "./ui/button";
import { Input } from "./ui/input";
import { Label } from "./ui/label";
import { Textarea } from "./ui/textarea";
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
      <h2 className="font-semibold">{rule ? "Sửa quy tắc" : "Thêm quy tắc"}</h2>
      <p className="text-xs text-muted-foreground">
        {(rule ? rule.store_id : store)
          ? "Quy tắc tại cửa hàng đã chọn"
          : "Quy tắc chung · chỉ Owner quản lý"}
        . Lịch sử biên bản không đổi.
      </p>
      {rule && (
        <>
          <Label htmlFor="rule-code">Mã quy tắc</Label>
          <Input id="rule-code" value={code} readOnly disabled />
        </>
      )}
      <Label htmlFor="rule-name">Tên quy tắc</Label>
      <Input
        id="rule-name"
        value={name}
        onChange={(e) => setName(e.target.value)}
        required
        maxLength={200}
      />
      <Label htmlFor="rule-category">Danh mục</Label>
      <Input id="rule-category" value={category} onChange={(e) => setCategory(e.target.value)} />
      <div className="grid grid-cols-2 gap-3">
        <div>
          <Label htmlFor="severity">Cấp độ</Label>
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
      <Label htmlFor="rule-description">Mô tả quy tắc</Label>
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
        Lưu quy tắc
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
      <Label htmlFor="report-employee">Nhân viên vi phạm</Label>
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
      <Label htmlFor="report-rule">Quy tắc vi phạm</Label>
      <select
        id="report-rule"
        className={selectClass}
        value={rule}
        onChange={(e) => setRule(e.target.value)}
        required
      >
        <option value="">Chọn quy tắc</option>
        {rules
          .filter((v) => v.active && (!v.store_id || v.store_id === store))
          .map((v) => (
            <option key={v.id} value={v.id}>
              {v.violation_name} · {v.severity} · {v.point_deduction} điểm
            </option>
          ))}
      </select>
      <Label htmlFor="incident">Ngày xảy ra</Label>
      <Input
        id="incident"
        type="date"
        required
        value={date}
        onChange={(e) => setDate(e.target.value)}
      />
      <Label htmlFor="report-text">Mô tả biên bản</Label>
      <Textarea
        id="report-text"
        required
        value={text}
        maxLength={4000}
        onChange={(e) => setText(e.target.value)}
      />
      <p className="text-xs text-muted-foreground">
        Lưu biên bản trước, sau đó bổ sung ảnh private trong chi tiết.
      </p>
      {m.error && <p role="alert">{m.error}</p>}
      <Button disabled={m.isPending}>Lưu biên bản</Button>
    </form>
  );
}
export const statusLabels = { pending: "Chờ duyệt", approved: "Đã duyệt", rejected: "Từ chối" };
export function ViolationDetail({
  id,
  own,
  name,
  onClose,
}: {
  id: string;
  own: boolean;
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
  const r = query.data?.record;
  const v = query.data?.violator;
  // Nobody but the Owner approves a report they wrote themselves.
  const approver =
    !!r &&
    can(access, "violations.approve", r.store_id) &&
    (r.reported_by !== access?.userId || !!access?.owner);
  return (
    <section className="space-y-4 rounded-xl border bg-card p-5" aria-label="Chi tiết biên bản">
      <div className="flex justify-between gap-2">
        <h2 className="font-semibold">Chi tiết biên bản</h2>
        <Button variant="ghost" size="sm" onClick={onClose}>
          Đóng chi tiết
        </Button>
      </div>
      {query.isPending && <p role="status">Đang tải biên bản…</p>}
      {query.error && <p role="alert">{query.error.message}</p>}
      {r && (
        <>
          <h3 className="font-medium">
            {r.rule_snapshot?.violation_name ?? "Chưa có snapshot"} · {statusLabels[r.status]}
          </h3>
          <p className="text-sm">
            {r.incident_date} · {r.rule_snapshot?.severity} · {r.rule_snapshot?.point_deduction}{" "}
            điểm {r.status === "approved" ? "chính thức" : "(chưa tính)"}
          </p>
          <div className="rounded-lg border bg-muted/40 p-3" aria-label="Người vi phạm">
            <h4 className="mb-2 text-sm font-semibold">Người vi phạm</h4>
            <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 text-sm">
              <dt className="text-muted-foreground">Họ tên</dt>
              <dd className="font-medium">
                {v?.full_name ?? name ?? "Không hiển thị"}
                {own && " (bạn)"}
              </dd>
              <dt className="text-muted-foreground">Mã nhân viên</dt>
              <dd>{v?.employee_code || "—"}</dd>
              <dt className="text-muted-foreground">Vị trí</dt>
              <dd>{v?.position || "—"}</dd>
              <dt className="text-muted-foreground">Cửa hàng</dt>
              <dd>{access?.stores.find((s) => s.id === r.store_id)?.store_name ?? "—"}</dd>
              <dt className="text-muted-foreground">Người lập</dt>
              <dd>
                <PersonName id={r.reported_by} />
              </dd>
            </dl>
          </div>
          <p className="whitespace-pre-wrap text-sm">{r.description}</p>
          <p className="text-sm">Giải trình: {r.employee_explanation ?? "Chưa có"}</p>
          {r.status === "pending" && (own || approver) && (
            <div className="space-y-2">
              <Label htmlFor="detail-text">{own ? "Nội dung giải trình" : "Lý do xử lý"}</Label>
              <Textarea
                id="detail-text"
                value={text}
                maxLength={4000}
                onChange={(e) => setText(e.target.value)}
              />
              {own && (
                <Button
                  disabled={x.isPending || !text.trim()}
                  onClick={() => x.mutate({ id, text, expected_updated_at: r.updated_at })}
                >
                  Gửi giải trình
                </Button>
              )}
              {approver && (
                <div className="flex gap-2">
                  <Button
                    disabled={d.isPending || !text.trim()}
                    onClick={() =>
                      d.mutate({
                        id,
                        status: "approved",
                        reason: text,
                        expected_updated_at: r.updated_at,
                      })
                    }
                  >
                    Phê duyệt
                  </Button>
                  <Button
                    variant="outline"
                    disabled={d.isPending || !text.trim()}
                    onClick={() =>
                      d.mutate({
                        id,
                        status: "rejected",
                        reason: text,
                        expected_updated_at: r.updated_at,
                      })
                    }
                  >
                    Từ chối
                  </Button>
                </div>
              )}
            </div>
          )}
          {(d.error || x.error) && <p role="alert">{d.error || x.error}</p>}
          {r.status === "pending" &&
            (own ||
              r.reported_by === access?.userId ||
              can(access, "violations.approve", r.store_id)) && <ViolationUpload id={id} />}
          <div className="space-y-2">
            {query.data?.evidence.map((e) => (
              <EvidenceButton key={e.id} id={e.id} />
            ))}
          </div>
          <h3 className="font-semibold">Lịch sử trạng thái và giải trình</h3>
          <ol className="space-y-2 text-sm">
            {query.data?.events.map((e) => (
              <li key={e.id} className="border-l-2 pl-3">
                <p>
                  {e.event_type} · {e.from_status ?? "Mới"} → {e.to_status}
                </p>
                <p className="text-xs text-muted-foreground">
                  <PersonName id={e.actor_id} /> · {new Date(e.created_at).toLocaleString("vi-VN")}
                </p>
                {(e.reason || e.explanation) && <p>{e.reason || e.explanation}</p>}
              </li>
            ))}
          </ol>
          <p className="text-xs text-muted-foreground">
            Biên bản đã xử lý không sửa hoặc xóa. Điểm lấy từ snapshot khi lập.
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
      <h2 className="font-semibold">Lịch sử quy tắc</h2>
      {q.isPending && <p role="status">Đang tải lịch sử quy tắc…</p>}
      {q.error && <p role="alert">{q.error.message}</p>}
      {q.data?.versions.map((v) => (
        <article key={v.id} className="border-b pb-2 text-sm">
          <p>
            {v.snapshot.violation_name} · {v.snapshot.severity} · {v.snapshot.point_deduction} điểm
            · {v.snapshot.active ? "Áp dụng" : "Ngừng áp dụng"}
          </p>
          <p className="text-xs text-muted-foreground">
            <PersonName id={v.actor_id} /> · {new Date(v.created_at).toLocaleString("vi-VN")}
          </p>
        </article>
      ))}
      {q.data && !q.data.versions.length && (
        <p className="text-sm">Chưa có phiên bản được ghi nhận.</p>
      )}
      <div className="flex gap-2">
        <Button
          size="sm"
          variant="outline"
          disabled={page === 1}
          onClick={() => setPage((p) => p - 1)}
        >
          Lịch sử trước
        </Button>
        <Button
          size="sm"
          variant="outline"
          disabled={page * 20 >= (q.data?.count ?? 0)}
          onClick={() => setPage((p) => p + 1)}
        >
          Lịch sử sau
        </Button>
      </div>
    </section>
  );
}
