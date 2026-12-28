// Logo animation when the app is opened (its home screen icon opens "/"). Styles: .splash in styles.css.
// Pure CSS over the page: the app loads underneath, and a failing script can never leave it stuck.
// The server turns "/" into "/?from=&to=", so empty search values still count as opening the app.
// Once per opening, and never for a scanned QR code, a tapped notice or an email link.
export const SPLASH_SCRIPT = `try{if(location.pathname==="/"&&!/=[^&]/.test(location.search)&&!location.hash&&!sessionStorage.getItem("brewsip-splash")){sessionStorage.setItem("brewsip-splash","1");document.documentElement.dataset.splash=""}}catch(e){}`;

export function Splash() {
  return (
    <>
      <script dangerouslySetInnerHTML={{ __html: SPLASH_SCRIPT }} />
      <div className="splash" aria-hidden="true">
        <div className="splash-logo">
          <div className="splash-b">
            <i className="splash-stem" />
            <i className="splash-bean" />
          </div>
          <i className="splash-word" />
          <i className="splash-coffee" />
        </div>
      </div>
    </>
  );
}
