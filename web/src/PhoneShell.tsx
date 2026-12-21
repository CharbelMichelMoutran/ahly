import { useEffect, useRef, useState, type ReactNode } from "react";

/// A pretend iPhone for the landing page: it starts on a home screen with the app's icon, opens the app with
/// the iOS zoom when the icon is tapped, and goes back home from the home bar at the bottom.
export default function PhoneShell({ icon, label, theme, children }: { icon: string; label: string; theme?: string; children: ReactNode }) {
  const [open, setOpen] = useState(false);
  const [closing, setClosing] = useState(false);
  const [origin, setOrigin] = useState("50% 50%");
  const iconRef = useRef<HTMLButtonElement>(null);
  const time = useClock();

  const launch = () => {
    const button = iconRef.current;
    const screen = button?.closest(".shell");
    if (button && screen) {
      const b = button.getBoundingClientRect();
      const s = screen.getBoundingClientRect();
      setOrigin(`${b.left - s.left + b.width / 2}px ${b.top - s.top + b.height / 2}px`);
    }
    setOpen(true);
  };

  const goHome = () => {
    setClosing(true);
    window.setTimeout(() => {
      setOpen(false);
      setClosing(false);
    }, 260);
  };

  return (
    <div className={`shell ${theme ?? ""}`}>
      <div className={`status-bar ${open ? "on-app" : ""}`} aria-hidden>
        <span>{time}</span>
        <span className="status-icons">
          <svg width="18" height="12" viewBox="0 0 18 12"><rect x="0" y="8" width="3" height="4" rx="1" /><rect x="5" y="5.5" width="3" height="6.5" rx="1" /><rect x="10" y="3" width="3" height="9" rx="1" /><rect x="15" y="0" width="3" height="12" rx="1" /></svg>
          <svg width="26" height="12" viewBox="0 0 26 12"><rect x="0.5" y="0.5" width="22" height="11" rx="3.5" fill="none" stroke="currentColor" opacity="0.4" /><rect x="2" y="2" width="17" height="8" rx="2" /><rect x="24" y="4" width="1.5" height="4" rx="0.75" opacity="0.4" /></svg>
        </span>
      </div>

      {!open && (
        <div className="home-screen">
          <div className="home-grid">
            <button ref={iconRef} className="app-icon" onClick={launch} aria-label={`Open ${label}`}>
              <img src={icon} alt="" />
              <span>{label}</span>
            </button>
          </div>
          <p className="home-hint">Tap {label} to open it</p>
        </div>
      )}

      {open && (
        <div className={`app-window ${closing ? "closing" : ""}`} style={{ transformOrigin: origin }}>
          <div className="app-body">{children}</div>
          <button className="home-bar" onClick={goHome} aria-label={`Close ${label} and go to the home screen`}><span /></button>
        </div>
      )}
    </div>
  );
}

/// "9:41"-style time that follows the real clock.
function useClock() {
  const format = () => new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" }).replace(/\s?[AP]M$/, "");
  const [time, setTime] = useState(format);
  useEffect(() => {
    const timer = window.setInterval(() => setTime(format()), 15_000);
    return () => clearInterval(timer);
  }, []);
  return time;
}
