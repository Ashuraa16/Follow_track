(function () {
  "use strict";
  let active = null;
  function toast(message, type = "info", duration = 3600) {
    if (!message) return;
    let region = document.querySelector(".ft-toast-region");
    if (!region) {
      region = document.createElement("div");
      region.className = "ft-toast-region";
      region.setAttribute("aria-live", "polite");
      region.setAttribute("aria-atomic", "true");
      document.body.appendChild(region);
    }
    if (active) active.remove();
    const item = document.createElement("div");
    item.className = `ft-toast ${type}`;
    item.setAttribute("role", type === "error" ? "alert" : "status");
    item.textContent = message;
    region.appendChild(item);
    active = item;
    window.setTimeout(() => {
      if (active === item) active = null;
      item.remove();
    }, duration);
  }
  window.FollowTrackNotifications = Object.freeze({ toast });
})();
