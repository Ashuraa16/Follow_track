(() => {
  "use strict";
  const KEY = "followTrack_dashboard_theme_v2";
  const root = document.documentElement;
  const button = () => document.getElementById("dashboardThemeToggle");
  const valid = value => value === "light" || value === "dark";
  let preference = null;\n  let transitionTimer = 0;

  try {
    const saved = localStorage.getItem(KEY);
    preference = valid(saved) ? saved : null;
  } catch (_) {}

  function render(theme) {
    root.dataset.ftTheme = theme;
    root.style.colorScheme = theme;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = theme === "light" ? "#f5f7fc" : "#080b13";
    const control = button();
    if (!control) return;
    control.dataset.theme = theme;
    control.setAttribute("aria-label", theme === "dark" ? "Switch to light mode" : "Switch to dark mode");
    control.setAttribute("aria-pressed", String(theme === "light"));
    control.title = theme === "dark" ? "Switch to light mode" : "Switch to dark mode";
    control.innerHTML = theme === "dark"
      ? '<span class="theme-toggle-icon" aria-hidden="true">☀</span>'
      : '<span class="theme-toggle-icon" aria-hidden="true">☾</span>';
  }

  // Keep the established dark default; persist explicit user choices across the library and workspace.
  render(preference || "dark");

  function bindToggle() {
    const control = button();
    if (!control || control.dataset.themeBound === "true") return;
    control.dataset.themeBound = "true";
    control.addEventListener("click", () => {
      preference = root.dataset.ftTheme === "dark" ? "light" : "dark";
      root.dataset.ftThemeSwitching = "true";
      try { localStorage.setItem(KEY, preference); } catch (_) {}
      render(preference);
      window.clearTimeout(window.__ftThemeTransitionTimer);
      window.__ftThemeTransitionTimer = window.setTimeout(() => { delete root.dataset.ftThemeSwitching; }, 260);
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", bindToggle, { once:true });
  } else {
    bindToggle();
  }
})();