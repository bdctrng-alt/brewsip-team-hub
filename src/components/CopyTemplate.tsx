import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { saveTemplate } from "@/lib/operations.functions";
import { templateCopy, type Template } from "@/lib/operations";
import { Button } from "./ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "./ui/dialog";
import { OperationError, useOperationalWrite } from "./OperationalUI";

/** Owner 2027-01-01: take a checklist from one store to another. The copy starts switched off, so nothing the other store uses changes. */
export function CopyTemplate({
  t,
  stores,
  onOpenCopy,
}: {
  t: Template;
  /** The other stores where this person may manage templates. */
  stores: { id: string; store_name: string }[];
  onOpenCopy: (copy: Template) => void;
}) {
  const [open, setOpen] = useState(false);
  const [picked, setPicked] = useState<string>();
  const [made, setMade] = useState<Template>();
  const save = useServerFn(saveTemplate);
  const copy = useOperationalWrite(
    (to: string) => save({ data: templateCopy(t, to) }),
    (r) => setMade(r),
  );
  const to = stores.find((s) => s.id === picked) ?? stores[0];
  if (!to) return null;
  return (
    <>
      <Button
        variant="outline"
        onClick={() => {
          setMade(undefined);
          copy.clearError();
          setOpen(true);
        }}
      >
        Sao chép
      </Button>
      <Dialog open={open} onOpenChange={(o) => !copy.isPending && setOpen(o)}>
        <DialogContent>
          <DialogTitle>
            {made ? `Đã chép sang ${to.store_name}` : `Sao chép “${t.name}”`}
          </DialogTitle>
          <DialogDescription className="text-base">
            {made
              ? "Bản sao đang ở trạng thái Ngừng dùng. Mở ra xem lại, khi nào muốn dùng thì bật lên."
              : `Chép đủ ${t.items.length} việc, mức việc và các tùy chọn. Riêng người phụ trách thì chọn lại ở quán mới. Bản sao chưa dùng ngay, các mẫu quán đó đang dùng vẫn giữ nguyên.`}
          </DialogDescription>
          {!made && stores.length > 1 && (
            <fieldset>
              <legend className="mb-1 text-sm font-medium">Chép sang quán</legend>
              <div className="grid gap-2">
                {stores.map((s) => (
                  <Button
                    key={s.id}
                    type="button"
                    className="h-11"
                    variant={s.id === to.id ? "default" : "outline"}
                    aria-pressed={s.id === to.id}
                    disabled={copy.isPending}
                    onClick={() => setPicked(s.id)}
                  >
                    {s.store_name}
                  </Button>
                ))}
              </div>
            </fieldset>
          )}
          <OperationError error={copy.error} />
          <div className="flex gap-2">
            <Button
              type="button"
              variant="outline"
              className="h-11"
              disabled={copy.isPending}
              onClick={() => setOpen(false)}
            >
              Đóng
            </Button>
            {made ? (
              <Button
                type="button"
                className="h-11 flex-1"
                onClick={() => {
                  setOpen(false);
                  onOpenCopy(made);
                }}
              >
                Mở bản sao
              </Button>
            ) : (
              <Button
                type="button"
                className="h-11 flex-1"
                disabled={copy.isPending}
                onClick={() => copy.mutate(to.id)}
              >
                {copy.isPending ? "Đang chép…" : `Chép sang ${to.store_name}`}
              </Button>
            )}
          </div>
        </DialogContent>
      </Dialog>
    </>
  );
}
