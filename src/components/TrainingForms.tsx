import { PersonName } from "@/components/PersonName";
import { useAuth } from "@/components/AuthProvider";
import { useState, type FormEvent } from "react";
import { useServerFn } from "@tanstack/react-start";
import { saveMaterial, saveCategory, acknowledgeTraining } from "@/lib/operations.functions";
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
}: {
  material: Material | null;
  storeId: string;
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
  const approver = canApproveMaterial(access, material, storeId);
  const [validation, setValidation] = useState("");
  const save = useServerFn(saveMaterial);
  const mutation = useOperationalWrite(
    (data: MaterialInput) => save({ data }),
    (r) => {
      setSaved(r);
      setForm({ ...r, status: formStatus(r.status), expected_revision: r.revision });
      setValidation("Đã lưu tài liệu.");
    },
  );
  function submit(e: FormEvent) {
    e.preventDefault();
    const parsed = materialInput.safeParse(form);
    if (!parsed.success) {
      setValidation("Kiểm tra tên tài liệu, đường dẫn HTTPS và vai trò áp dụng.");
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
        <DialogTitle>{saved ? "Chỉnh sửa tài liệu" : "Thêm tài liệu"}</DialogTitle>
        <DialogDescription>
          Lưu bản nháp trước khi tải tệp. Đổi nội dung tạo phiên bản mới và yêu cầu học lại.
        </DialogDescription>
        <form onSubmit={submit} className="space-y-4">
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
            <span>Nội dung đào tạo</span>
            <textarea
              className="min-h-40 w-full rounded-md border bg-background p-3"
              value={form.body}
              onChange={(e) => setForm({ ...form, body: e.target.value })}
            />
          </label>
          <label className="block space-y-1">
            <span>Đường dẫn video HTTPS</span>
            <Input
              type="url"
              value={form.video_url}
              onChange={(e) => setForm({ ...form, video_url: e.target.value })}
            />
          </label>
          <fieldset className="space-y-2">
            <legend className="mb-1">Ai cần học tài liệu này?</legend>
            <p className="mb-2 text-xs text-muted-foreground">
              Chỉ những vị trí được tích mới thấy tài liệu và được tính vào tiến độ đào tạo.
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
              <span>Trạng thái tài liệu</span>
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
                  Soạn xong chọn &quot;Gửi duyệt&quot;; Owner hoặc người được ủy quyền duyệt thì tài
                  liệu mới áp dụng.
                </span>
              )}
            </label>
            <label className="space-y-1">
              <span>Thứ tự tài liệu</span>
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
                Phiên bản {saved.revision} · Người tạo: <PersonName id={saved.created_by} />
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
                    Gỡ tệp khỏi phiên bản mới
                  </Button>
                </div>
              ))}
            </div>
          )}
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
        <DialogDescription>
          Danh mục thuộc cửa hàng đang chọn; lưu trữ không xóa lịch sử.
        </DialogDescription>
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
              Lưu trữ danh mục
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
  const ack = useServerFn(acknowledgeTraining);
  const mutation = useOperationalWrite((data: { id: string; revision: number }) => ack({ data }));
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
          Phiên bản {material.revision} · {statuses[material.status]} · Cập nhật{" "}
          {new Date(material.updated_at).toLocaleString("vi-VN")}
        </DialogDescription>
        <p>{material.description}</p>
        <div className="whitespace-pre-wrap rounded-lg bg-muted p-4 text-sm">
          {material.body || "Tài liệu không có nội dung văn bản."}
        </div>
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
        <OperationError error={mutation.error} />
        {material.status === "published" && (
          <Button
            disabled={done || mutation.isPending}
            onClick={() => mutation.mutate({ id: material.id, revision: material.revision })}
          >
            {done ? "Đã hoàn thành phiên bản này" : "Xác nhận hoàn thành đào tạo"}
          </Button>
        )}
      </DialogContent>
    </Dialog>
  );
}
