(() => {
  "use strict";
  const KEY = "followTrack_dashboard_theme_v1";
  const root = document.documentElement;
  const shell = () => document.querySelector(".shell");
  const toggle = () => document.getElementById("dashboardThemeToggle");
  const media = window.matchMedia?.("(prefers-color-scheme: dark)");
  const valid = value => value === "light" || value === "dark";
  let preference = null;

  try {
    const stored = localStorage.getItem(KEY);
    preference = valid(stored) ? stored : null;
  } catch (_) {}

  function applyTheme(value) {
    const theme = valid(value) ? value : (media?.matches ? "dark" : "light");
    root.dataset.ftTheme = theme;
    root.style.colorScheme = theme;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = theme === "dark" ? "#080b13" : "#f5f7fb";
    const button = toggle();
    if (button) {
      button.dataset.theme = theme;
      button.setAttribute("aria-label", theme === "dark" ? "Switch to light mode" : "Switch to dark mode");
      button.setAttribute("aria-pressed", String(theme === "dark"));
      button.innerHTML = theme === "dark"
        ? '<span aria-hidden="true">☀</span><span class="theme-toggle-label">Light</span>'
        : '<span aria-hidden="true">☾</span><span class="theme-toggle-label">Dark</span>';
    }
  }

  // Apply the saved/system preference before the dashboard becomes visible.
  applyTheme(preference);

  function syncVisibility() {
    const currentShell = shell();
    const button = toggle();
    if (!currentShell || !button) return;
    const authenticatedApp = !currentShell.classList.contains("auth-required")
      && !document.getElementById("authOverlay")?.hidden;
    const signedInDashboard = !currentShell.classList.contains("auth-required")
      && document.getElementById("authOverlay")?.hidden !== false;
    button.hidden = !signedInDashboard;
  }

  document.addEventListener("DOMContentLoaded", () => {
    const button = toggle();
    if (button) {
      button.addEventListener("click", () => {
        preference = root.dataset.ftTheme === "dark" ? "light" : "dark";
        try { localStorage.setItem(KEY, preference); } catch (_) {}
        applyTheme(preference);
      });
    }
    const currentShell = shell();
    if (currentShell) {
      new MutationObserver(syncVisibility).observe(currentShell, {attributes:true,attributeFilter:["class"]});
    }
    const auth = document.getElementById("authOverlay");
    if (auth) new MutationObserver(syncVisibility).observe(auth, {attributes:true,attributeFilter:["hidden"]});
    syncVisibility();
  });

  media?.addEventListener?.("change", event => {
    if (!preference) applyTheme(event.matches ? "dark" : "light");
  });
})();