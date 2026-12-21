(() => {
  "use strict";
  const KEY = "followTrack_dashboard_theme_v2";
  const root = document.documentElement;
  const button = () => document.getElementById("dashboardThemeToggle");
  const valid = value => value === "light" || value === "dark";
  let preference = null;

  try {
    const saved = localStorage.getItem(KEY);
    preference = valid(saved) ? saved : null;
  } catch (_) {}

  function render(theme) {
    root.dataset.ftTheme = theme;
    root.style.colorScheme = theme;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = theme === "light" ? "#f4f6fb" : "#080b13";
    const control = button();
    if (!control) return;
    control.dataset.theme = theme;
    control.setAttribute("aria-label", theme === "dark" ? "Switch to light mode" : "Switch to dark mode");
    control.setAttribute("aria-pressed", String(theme === "light"));
    control.title = theme === "dark" ? "Switch to light mode" : "Switch to dark mode";
    control.innerHTML = theme === "dark"
      ? '<span class="theme-toggle-icon" aria-hidden="true">☀</span><span class="theme-toggle-label">Light mode</span>'
      : '<span class="theme-toggle-icon" aria-hidden="true">☾</span><span class="theme-toggle-label">Dark mode</span>';
  }

  // Preserve Follow Track's established dark appearance unless the user has already chosen a theme.
  render(preference || "dark");

  document.addEventListener("DOMContentLoaded", () => {
    const control = button();
    if (!control) return;
    control.addEventListener("click", () => {
      preference = root.dataset.ftTheme === "dark" ? "light" : "dark";
      try { localStorage.setItem(KEY, preference); } catch (_) {}
      render(preference);
    });
  });
})();