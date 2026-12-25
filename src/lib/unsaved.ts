/** One flag for the whole app: a page has changes that are not saved yet (Xếp lịch, Đăng ký ca). */
let unsaved = false;
export const setUnsaved = (v: boolean) => {
  unsaved = v;
};
/** True when leaving is fine: nothing unsaved, or the person agreed to lose it. */
export const confirmLeave = () =>
  !unsaved || window.confirm("Phần bạn vừa chọn chưa lưu. Rời đi sẽ mất phần này. Vẫn rời đi?");
