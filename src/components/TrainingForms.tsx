import { PersonName } from "@/components/PersonName";
import { useAuth } from "@/components/AuthProvider";
import { useState, type FormEvent } from "react";
import { useServerFn } from "@tanstack/react-start";
import { saveMaterial, saveCategory } from "@/lib/operations.functions";
import {
  materialInput,
  operationalRoles,
  statuses,
  authorStatuses,
  currentCompletion,
  canApproveMaterial,
  type Material,
  type MaterialInput,
  type Category,
  type Completion,
} from "@/lib/operations";
import { ROLES } from "@/lib/nav";
import { Dialog, DialogContent, DialogTitle, DialogDescription } from "./ui/dialog";
import { Input } from "./ui/input";
import { Button } from "./ui/button";
import { LearnedStep, QuizEditor, TrainingReader } from "./TrainingQuiz";
import { FileUpload, OperationError, PrivateFile, useOperationalWrite } from "./OperationalUI";
const selectClass = "h-10 w-full rounded-md border bg-background px-3";
// A returned material is edited and sent again for approval.
const formStatus = (st: Material["status"]): MaterialInput["status"] =>
  st === "rejected" || st === "changes_requested" ? "review" : st;
export function MaterialForm({
  material,
  storeId,
  categories,
  onClose,
  copied,
  viewing,
}: {
  material: Material | null;
  storeId: string;
  /** Just made with "Sao chép": what could not be copied along. */
  copied?: string[] | undefined;
  /** The store chosen at the top of the page: a material saved for another one leaves this list. */
  viewing?: string | undefined;
  categories: Category[];
  onClose: () => void;
}) {
  const [form, setForm] = useState<MaterialInput>(
    material
      ? {
          ...material,
          // A returned material is edited and sent again for approval.
          status: formStatus(material.status),
          expected_revision: material.revision,
        }
      : {
          store_id: storeId,
          category_id: null,
          title: "",
          description: "",
          body: "",
          video_url: "",
          status: "draft",
          target_roles: ["staff", "shift_leader", "manager", "partner"],
          attachment_paths: [],
          sort_order: 0,
        },
  );
  const [saved, setSaved] = useState<Material | null>(material);
  const { access } = useAuth();
  // Only the Owner decides which stores use a material (SQL 115); others write for their own store.
  const [stores, setStores] = useState<string[]>(
    material?.use?.stores.map((s) => s.id) ?? [storeId],
  );
  const choices = (access?.stores ?? []).filter((s) => s.is_active || stores.includes(s.id));
  const picks = !!access?.owner && choices.length > 1;
  const names = choices.filter((s) => stores.includes(s.id)).map((s) => s.store_name);
  const approver = canApproveMaterial(access, material, storeId);
  const [validation, setValidation] = useState("");
  const save = useServerFn(saveMaterial);
  const mutation = useOperationalWrite(
    (data: MaterialInput) => save({ data }),
    (r) => {
      setSaved(r);
      setForm({ ...r, status: formStatus(r.status), expected_revision: r.revision });
      setValidation(
        picks && viewing && viewing !== "all" && !stores.includes(viewing)
          ? `Đã lưu tài liệu. Muốn xem lại bài này, chọn ${names.join(" hoặc ")} ở ô cửa hàng đầu trang.`
          : "Đã lưu tài liệu.",
      );
    },
  );
  function submit(e: FormEvent) {
    e.preventDefault();
    if (picks && !stores.length) {
      setValidation("Chọn ít nhất một cửa hàng dùng bài này.");
      return;
    }
    const parsed = materialInput.safeParse(picks ? { ...form, stores } : form);
    if (!parsed.success) {
      setValidation(
        "Kiểm tra lại tên tài liệu, link video (phải bắt đầu bằng https://) và chọn ai cần học.",
      );
      return;
    }
    setValidation("");
    mutation.mutate(parsed.data);
  }
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o && !mutation.isPending) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-2xl">
        <DialogTitle>
          {copied ? "Sửa bản sao" : saved ? "Chỉnh sửa tài liệu" : "Thêm tài liệu"}
        </DialogTitle>
        <DialogDescription>
          Muốn đính kèm tệp: bấm Lưu trước, rồi tải tệp lên. Nếu sửa nội dung, mọi người sẽ phải học
          lại.
        </DialogDescription>
        {copied && (
          <p role="status" className="rounded-lg bg-amber-50 p-3 text-sm text-amber-950">
            Đây là bản nháp, nhân viên chưa thấy. Bài gốc vẫn giữ nguyên. Sửa xong, đổi Trạng thái
            thành {approver ? "“Đã duyệt”" : "“Gửi duyệt”"} rồi bấm Lưu.
            {copied.length > 0 && ` Chưa chép được ${copied.join(" và ")}, bạn thêm lại giúp.`}
          </p>
        )}
        <form onSubmit={submit} className="space-y-4">
          {picks && (
            <fieldset className="rounded-lg border p-3">
              <legend className="px-1 font-semibold">Cửa hàng nào dùng bài này?</legend>
              {choices.map((s) => (
                <label key={s.id} className="flex min-h-11 cursor-pointer items-center gap-3">
                  <input
                    type="checkbox"
                    className="size-5 shrink-0"
                    checked={stores.includes(s.id)}
                    onChange={(e) =>
                      setStores(
                        e.target.checked ? [...stores, s.id] : stores.filter((x) => x !== s.id),
                      )
                    }
                  />
                  {s.store_name}
                </label>
              ))}
              <p className="text-xs text-muted-foreground">
                {names.length > 1
                  ? `Một bài dùng chung: sửa một lần là đổi ở cả ${names.join(" và ")}.`
                  : "Chỉ nhân viên của cửa hàng được tích mới thấy bài này."}
              </p>
            </fieldset>
          )}
          <label className="block space-y-1">
            <span>Tên tài liệu</span>
            <Input
              required
              value={form.title}
              onChange={(e) => setForm({ ...form, title: e.target.value })}
            />
          </label>
          <label className="block space-y-1">
            <span>Danh mục</span>
            <select
              className={selectClass}
              value={form.category_id ?? ""}
              onChange={(e) => setForm({ ...form, category_id: e.target.value || null })}
            >
              <option value="">Chưa phân loại</option>
              {categories
                .filter((c) => c.store_id === storeId && !c.is_archived)
                .map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
            </select>
          </label>
          <label className="block space-y-1">
            <span>Mô tả</span>
            <Input
              value={form.description}
              onChange={(e) => setForm({ ...form, description: e.target.value })}
            />
          </label>
          <label className="block space-y-1">
            <span>Nội dung</span>
            <span className="block text-xs text-muted-foreground">
              Dòng bắt đầu bằng ## là tiêu đề, dòng bắt đầu bằng - là gạch đầu dòng.
            </span>
            <textarea
              className="min-h-40 w-full rounded-md border bg-background p-3"
              value={form.body}
              onChange={(e) => setForm({ ...form, body: e.target.value })}
            />
          </label>
          <label className="block space-y-1">
            <span>Link video (không bắt buộc)</span>
            <Input
              type="url"
              value={form.video_url}
              onChange={(e) => setForm({ ...form, video_url: e.target.value })}
            />
          </label>
          <fieldset className="space-y-2">
            <legend className="mb-1">Ai cần học tài liệu này?</legend>
            <p className="mb-2 text-xs text-muted-foreground">
              Chỉ những vị trí được tích mới thấy và phải học tài liệu này.
            </p>
            {operationalRoles.map((role) => (
              <label key={role} className="mr-4 inline-flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={form.target_roles.includes(role)}
                  onChange={(e) =>
                    setForm({
                      ...form,
                      target_roles: e.target.checked
                        ? [...form.target_roles, role]
                        : form.target_roles.filter((r) => r !== role),
                    })
                  }
                />
                {ROLES.find((r) => r.key === role)?.label}
              </label>
            ))}
          </fieldset>
          <div className="grid grid-cols-2 gap-3">
            <label className="space-y-1">
              <span>Trạng thái</span>
              <select
                className={selectClass}
                value={form.status}
                onChange={(e) =>
                  setForm({ ...form, status: e.target.value as MaterialInput["status"] })
                }
              >
                {authorStatuses
                  .filter((k) => k !== "published" || approver || material?.status === "published")
                  .map((k) => (
                    <option key={k} value={k}>
                      {k === "review" ? "Gửi duyệt" : statuses[k]}
                    </option>
                  ))}
              </select>
              {!approver && (
                <span className="block text-xs text-muted-foreground">
                  Soạn xong chọn &quot;Gửi duyệt&quot;. Owner duyệt xong thì nhân viên mới thấy.
                </span>
              )}
            </label>
            <label className="space-y-1">
              <span>Thứ tự hiển thị</span>
              <Input
                type="number"
                min={0}
                value={form.sort_order}
                onChange={(e) => setForm({ ...form, sort_order: Number(e.target.value) })}
              />
            </label>
          </div>
          {saved && (
            <div className="space-y-3 rounded-lg border p-3">
              <p className="text-sm">
                Người tạo: <PersonName id={saved.created_by} />
              </p>
              <FileUpload
                kind="materials"
                id={saved.id}
                onUploaded={(path) =>
                  setForm((f) => ({ ...f, attachment_paths: [...f.attachment_paths, path] }))
                }
              />
              {form.attachment_paths.map((path) => (
                <div key={path} className="space-y-1">
                  <PrivateFile path={path} />
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    onClick={() =>
                      setForm({
                        ...form,
                        attachment_paths: form.attachment_paths.filter((p) => p !== path),
                      })
                    }
                  >
                    Gỡ tệp này
                  </Button>
                </div>
              ))}
            </div>
          )}
          {saved && <QuizEditor id={saved.id} />}
          {validation && (
            <p role="status" className="text-sm">
              {validation}
            </p>
          )}
          <OperationError error={mutation.error} />
          <div className="flex gap-2">
            <Button disabled={mutation.isPending} type="submit">
              {mutation.isPending ? "Đang lưu…" : "Lưu tài liệu"}
            </Button>
            <Button type="button" variant="outline" onClick={onClose} disabled={mutation.isPending}>
              Đóng
            </Button>
          </div>
        </form>
      </DialogContent>
    </Dialog>
  );
}
export function CategoryForm({
  category,
  storeId,
  onClose,
}: {
  category: Category | null;
  storeId: string;
  onClose: () => void;
}) {
  const [name, setName] = useState(category?.name ?? "");
  const [archived, setArchived] = useState(category?.is_archived ?? false);
  const save = useServerFn(saveCategory);
  const mutation = useOperationalWrite(
    (data: { id?: string; store_id: string; name: string; is_archived: boolean }) => save({ data }),
    onClose,
  );
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o && !mutation.isPending) onClose();
      }}
    >
      <DialogContent>
        <DialogTitle>{category ? "Sửa danh mục" : "Thêm danh mục"}</DialogTitle>
        <DialogDescription>Danh mục dùng cho cửa hàng đang chọn.</DialogDescription>
        <form
          className="space-y-4"
          onSubmit={(e) => {
            e.preventDefault();
            mutation.mutate({
              ...(category ? { id: category.id } : {}),
              store_id: storeId,
              name,
              is_archived: archived,
            });
          }}
        >
          <label className="block space-y-1">
            <span>Tên danh mục</span>
            <Input required value={name} onChange={(e) => setName(e.target.value)} />
          </label>
          {/* Archiving only applies to an existing category, so the add form hides it. */}
          {category && (
            <label className="flex gap-2">
              <input
                type="checkbox"
                checked={archived}
                onChange={(e) => setArchived(e.target.checked)}
              />
              Ngừng dùng danh mục này
            </label>
          )}
          <OperationError error={mutation.error} />
          <Button disabled={mutation.isPending}>Lưu danh mục</Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}
export function MaterialDetails({
  material,
  completions,
  onClose,
}: {
  material: Material;
  completions: Completion[];
  onClose: () => void;
}) {
  const done = currentCompletion(material, completions);
  return (
    <Dialog
      open
      onOpenChange={(o) => {
        if (!o) onClose();
      }}
    >
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-2xl">
        <DialogTitle>{material.title}</DialogTitle>
        <DialogDescription>
          {statuses[material.status]} · Cập nhật{" "}
          {new Date(material.updated_at).toLocaleString("vi-VN")}
        </DialogDescription>
        <TrainingReader intro={material.description ?? ""} text={material.body}>
          {material.video_url && (
            <a
              href={material.video_url}
              target="_blank"
              rel="noopener noreferrer"
              className="text-primary underline"
            >
              Xem video hướng dẫn
            </a>
          )}
          {material.attachment_paths.map((path) => (
            <PrivateFile key={path} path={path} />
          ))}
          {material.status === "published" && <LearnedStep material={material} done={done} />}
        </TrainingReader>
      </DialogContent>
    </Dialog>
  );
}
