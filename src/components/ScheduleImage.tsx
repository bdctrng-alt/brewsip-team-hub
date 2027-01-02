import { useEffect, useState } from "react";
import { Download, Image as ImageIcon, Send } from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import { weekLabel, type ScheduleWeek } from "@/lib/schedule";
import { drawWeekImage } from "@/lib/schedule-image";

/** Owner 2027-01-02: the whole week as one picture, to send to staff (Zalo) or keep. */
export function ScheduleImage({ d, storeName }: { d: ScheduleWeek; storeName: string }) {
  const [open, setOpen] = useState(false);
  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        <Button variant="outline" className="h-11">
          <ImageIcon /> Lưu ảnh cả tuần
        </Button>
      </DialogTrigger>
      <DialogContent className="max-h-[90dvh] max-w-3xl overflow-y-auto">
        <DialogTitle>Ảnh lịch làm cả tuần</DialogTitle>
        <DialogDescription>
          {storeName}, tuần {weekLabel(d.week_start)}
        </DialogDescription>
        {open && <Preview d={d} storeName={storeName} />}
      </DialogContent>
    </Dialog>
  );
}

function Preview({ d, storeName }: { d: ScheduleWeek; storeName: string }) {
  const [img, setImg] = useState<{ file: File; url: string } | null>(null);
  const [error, setError] = useState("");
  useEffect(() => {
    let stop = false;
    let url = "";
    setImg(null);
    setError("");
    drawWeekImage(d, storeName)
      .then((blob) => {
        if (stop) return;
        // Plain file name: some apps drop a name with Vietnamese marks.
        const file = new File([blob], `lich-lam-${d.week_start}.png`, { type: "image/png" });
        url = URL.createObjectURL(file);
        setImg({ file, url });
      })
      .catch((e) => !stop && setError(e instanceof Error ? e.message : "Không tạo được ảnh."));
    return () => {
      stop = true;
      if (url) URL.revokeObjectURL(url);
    };
  }, [d, storeName]);

  if (error) return <p role="alert">{error}</p>;
  if (!img) return <p className="text-sm text-muted-foreground">Đang tạo ảnh…</p>;
  const canSend = !!navigator.canShare?.({ files: [img.file] });
  const send = async () => {
    setError("");
    try {
      await navigator.share({ files: [img.file] });
    } catch (e) {
      // Closing the phone's share list is not a failure.
      if ((e as Error)?.name !== "AbortError")
        setError("Chưa gửi được. Bạn bấm Tải ảnh về rồi gửi từ thư viện ảnh.");
    }
  };
  return (
    <>
      {d.status !== "published" && (
        <p className="text-sm text-amber-700">
          Lịch này còn là bản nháp, trên ảnh có ghi “Bản nháp, chưa công bố”.
        </p>
      )}
      <img
        src={img.url}
        alt={`Lịch làm ${storeName} tuần ${weekLabel(d.week_start)}`}
        className="w-full rounded-lg border"
      />
      <div className="flex flex-col gap-2 sm:flex-row">
        {canSend && (
          <Button className="h-12 flex-1" onClick={send}>
            <Send /> Gửi ảnh (Zalo…)
          </Button>
        )}
        <Button asChild variant={canSend ? "outline" : "default"} className="h-12 flex-1">
          <a href={img.url} download={img.file.name}>
            <Download /> Tải ảnh về
          </a>
        </Button>
      </div>
    </>
  );
}
