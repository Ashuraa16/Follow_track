(function () {
  "use strict";
  const client = window.FollowTrackAuth?.client;
  if (!client) return;
  let channel = null;
  let visibleNoticeId = null;

  function showNotice(notice) {
    if (!notice?.id || visibleNoticeId === notice.id) return;
    visibleNoticeId = notice.id;
    try { sessionStorage.setItem("ft_account_event_notice", JSON.stringify({
      id: notice.id, event_type: notice.event_type, title: notice.title, message: notice.message
    })); } catch (_) {}
    let style = document.getElementById("ft-account-event-style");
    if (!style) {
      style = document.createElement("style");
      style.id = "ft-account-event-style";
      style.textContent = `
        .ft-account-event{position:fixed;inset:0;z-index:20000;display:grid;place-items:center;padding:20px;background:rgba(3,7,14,.86);backdrop-filter:blur(10px)}
        .ft-account-event__card{width:min(100%,460px);padding:26px;border:1px solid #725d9c;border-radius:18px;background:#111827;color:#f1f4fa;box-shadow:0 28px 90px #000b}
        .ft-account-event__card h2{margin:0 0 12px;font-size:21px}
        .ft-account-event__card p{margin:0;color:#c0cad8;font-size:13px;line-height:1.7}
        .ft-account-event__card button{width:100%;margin-top:22px;padding:12px;border:0;border-radius:10px;background:#a99af5;color:#111827;font:inherit;font-size:12px;font-weight:800;cursor:pointer}
      `;
      document.head.append(style);
    }
    const overlay = document.createElement("div");
    overlay.className = "ft-account-event";
    const card = document.createElement("section");
    card.className = "ft-account-event__card";
    card.setAttribute("role", "alertdialog");
    card.setAttribute("aria-modal", "true");
    const heading = document.createElement("h2");
    heading.textContent = notice.title || "Account access update";
    const message = document.createElement("p");
    message.textContent = notice.message || "Your account access has changed. Please contact the administration.";
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = "Acknowledge and sign out";
    button.addEventListener("click", async () => {
      button.disabled = true;
      button.textContent = "Signing out…";
      try {
        await client.from("account_event_notices").update({ acknowledged_at: new Date().toISOString() }).eq("id", notice.id);
      } catch (error) {
        console.warn("Could not acknowledge account notice:", error);
      }
      try { sessionStorage.removeItem("ft_account_event_notice"); } catch (_) {}
      await window.FollowTrackAuth.signOut();
      window.location.replace(window.FollowTrackConfig.loginUrl + "?message=" + encodeURIComponent(notice.title || "Your account access has changed."));
    });
    card.append(heading, message, button);
    overlay.append(card);
    document.body.append(overlay);
    button.focus();
  }

  async function start() {
    try {
      try {
        const cached = JSON.parse(sessionStorage.getItem("ft_account_event_notice") || "null");
        if (cached?.id) showNotice(cached);
      } catch (_) {}
      const { data, error } = await client.auth.getSession();
      if (error || !data?.session?.user?.id) return;
      const userId = data.session.user.id;
      const { data: pending, error: readError } = await client.from("account_event_notices")
        .select("id,event_type,title,message,created_at")
        .eq("user_id", userId).is("acknowledged_at", null)
        .order("created_at", { ascending: false }).limit(5);
      if (!readError && pending?.length) showNotice(pending[0]);
      if (channel) return;
      channel = client.channel("ft-account-events-" + userId)
        .on("postgres_changes", {
          event: "INSERT", schema: "public", table: "account_event_notices",
          filter: "user_id=eq." + userId
        }, payload => showNotice(payload.new))
        .subscribe();
    } catch (error) {
      console.warn("Account event notifications could not be initialized:", error);
    }
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start, { once: true });
  else void start();
})();
