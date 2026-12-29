// Waiting screen while the app opens or reloads: the Brewsip "b" opens and closes like a coffee bean
// on the same blue as the opening animation. Styles: .app-loading in styles.css.

/** Two waiting steps follow each other (login, then rights): one clock, so the motion does not jump. */
function oneClock(el: HTMLElement | null) {
  for (const a of el?.getAnimations?.({ subtree: true }) ?? []) a.startTime = 0;
}

export function AppLoading() {
  return (
    <div role="status" className="app-loading">
      <span className="sr-only">Đang mở ứng dụng…</span>
      <div ref={oneClock} className="app-loading-mark" aria-hidden="true">
        <div className="splash-logo">
          <div className="app-loading-b">
            <i className="app-loading-stem" />
            <i className="app-loading-bean" />
          </div>
        </div>
        <div className="app-loading-bar">
          <i />
        </div>
      </div>
      <p className="app-loading-slow">Mạng đang chậm, bạn chờ thêm chút nhé.</p>
    </div>
  );
}
