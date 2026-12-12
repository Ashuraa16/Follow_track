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
  function showAssignmentNotice(notification, onDismiss) {
    return new Promise(resolve => {
      let style = document.getElementById("ft-assignment-notice-style");
      if (!style) {
        style = document.createElement("style");
        style.id = "ft-assignment-notice-style";
        style.textContent = `
          .ft-assignment-notice{position:fixed;inset:0;z-index:10050;display:grid;place-items:center;padding:20px;background:rgba(3,7,14,.78);backdrop-filter:blur(10px)}
          .ft-assignment-notice__card{width:min(100%,440px);padding:28px;border:1px solid rgba(159,143,255,.35);border-radius:22px;background:linear-gradient(145deg,#151d2d,#0c121e);box-shadow:0 28px 90px rgba(0,0,0,.55);color:#edf2fa;font:inherit}
          .ft-assignment-notice__eyebrow{color:#a99bff;font-size:10px;font-weight:800;letter-spacing:1.8px}
          .ft-assignment-notice__card h2{margin:12px 0 9px;font-size:22px;line-height:1.25}
          .ft-assignment-notice__card p{margin:0;color:#b6c2d5;font-size:14px;line-height:1.65}
          .ft-assignment-notice__card button{width:100%;margin-top:22px;padding:12px 16px;border:0;border-radius:12px;background:linear-gradient(100deg,#8e7cf1,#67cbd4);color:#09111b;font-family:inherit;font-size:13px;font-weight:700;cursor:pointer}
        `;
        document.head.appendChild(style);
      }
      const overlay = document.createElement("div");
      overlay.className = "ft-assignment-notice";
      const dialog = document.createElement("section");
      dialog.className = "ft-assignment-notice__card";
      dialog.setAttribute("role", "dialog");
      dialog.setAttribute("aria-modal", "true");
      dialog.setAttribute("aria-labelledby", "ft-assignment-notice-title");
      const eyebrow = document.createElement("div");
      eyebrow.className = "ft-assignment-notice__eyebrow";
      eyebrow.textContent = "TRACK ASSIGNED";
      const title = document.createElement("h2");
      title.id = "ft-assignment-notice-title";
      title.textContent = notification?.title || "A new learning track was added";
      const message = document.createElement("p");
      message.textContent = notification?.message || "An administrator added a learning track to your library.";
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = "View my tracks";
      dialog.append(eyebrow, title, message, button);
      overlay.appendChild(dialog);
      document.body.appendChild(overlay);
      const close = async () => {
        button.disabled = true;
        try {
          if (typeof onDismiss === "function") await onDismiss();
          overlay.remove();
          resolve(true);
        } catch (error) {
          button.disabled = false;
          message.textContent = "The notice could not be marked as read. Try again. " + (error?.message || "");
          toast("Could not update your notification.", "error");
        }
      };
      button.addEventListener("click", close);
      button.focus();
    });
  }

  window.FollowTrackNotifications = Object.freeze({ toast, showAssignmentNotice });
})();
