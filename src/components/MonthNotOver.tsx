import { localDate } from "@/lib/performance";

/** Shown in "Gửi duyệt" while the month still has days to go. */
export function MonthNotOver({ month }: { month: string }) {
  if (localDate().slice(0, 7) > month) return null;
  return (
    <p className="font-medium text-amber-700">
      Tháng này chưa kết thúc. Gửi xong, giờ công và lịch của tháng bị khóa, các ngày còn lại sẽ
      không được tính. Nên chờ hết tháng.
    </p>
  );
}
