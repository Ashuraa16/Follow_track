(function () {
  "use strict";
  const auth = window.FollowTrackAuth;
  const receiptKey = "ft_signup_approval_receipt_v1";
  let lastApprovalNoticeStatus = null;

  function renderApprovalNotice(status) {
    document.querySelector("[data-approval-notice]")?.remove();
    const approved = status === "approved";
    const root = document.createElement("div");
    root.dataset.approvalNotice = "true";
    root.innerHTML = approved
      ? `<div class="ft-approval-backdrop" role="presentation"><section class="ft-approval-modal" role="dialog" aria-modal="true" aria-labelledby="ft-approval-title"><div class="ft-approval-icon" aria-hidden="true">✓</div><p class="ft-approval-kicker">FOLLOW PATH · ACCOUNT REVIEW</p><h2 id="ft-approval-title">Your account is approved</h2><p>Your account has been approved by the Super Admin. Sign in using your registered email or username and password to access your learning workspace.</p><a class="ft-button primary" href="${window.FollowTrackConfig.loginUrl}">Sign in to Follow Path</a><button class="ft-approval-dismiss" type="button">I’ll sign in later</button></section></div>`
      : '<aside class="ft-approval-pending" role="status"><button type="button" aria-label="Dismiss" class="ft-approval-x">×</button><strong>Account approval pending</strong><span>Your signup is saved. A Super Admin must review it before application access is enabled. We’ll show an update here when it is approved.</span></aside>';
    const style = document.createElement("style");
    style.textContent = '.ft-approval-backdrop{position:fixed;inset:0;z-index:99999;background:rgba(3,7,15,.78);backdrop-filter:blur(10px);display:grid;place-items:center;padding:22px}.ft-approval-modal{width:min(100%,440px);padding:34px;border:1px solid rgba(116,220,229,.28);border-radius:22px;background:#101827;color:#f4f7fb;box-shadow:0 28px 90px #0009;text-align:center}.ft-approval-icon{width:52px;height:52px;margin:0 auto 18px;border-radius:50%;display:grid;place-items:center;background:rgba(91,220,166,.14);color:#70e2b1;font-size:27px;font-weight:800}.ft-approval-kicker{font-size:10px;letter-spacing:1.6px;font-weight:800;color:#74dce5}.ft-approval-modal h2{font-size:26px;margin:10px 0}.ft-approval-modal p:not(.ft-approval-kicker){color:#aeb9c9;line-height:1.65;margin:0 0 24px}.ft-approval-modal .ft-button{display:block;text-decoration:none}.ft-approval-dismiss{margin-top:14px;border:0;background:none;color:#9eabbc;padding:10px;cursor:pointer}.ft-approval-pending{position:fixed;z-index:99998;right:20px;bottom:20px;width:min(390px,calc(100vw - 40px));padding:18px 42px 18px 18px;border:1px solid rgba(116,220,229,.25);border-radius:16px;background:#101827;color:#f4f7fb;box-shadow:0 18px 55px #0008;display:grid;gap:7px}.ft-approval-pending strong{font-size:14px}.ft-approval-pending span{font-size:12px;line-height:1.55;color:#aeb9c9}.ft-approval-x{position:absolute;right:12px;top:9px;border:0;background:none;color:#aeb9c9;font-size:22px;cursor:pointer}@media(max-width:520px){.ft-approval-modal{padding:26px 22px}.ft-approval-pending{right:12px;bottom:12px;width:calc(100vw - 24px)}}';
    root.appendChild(style);
    document.body.appendChild(root);
    root.querySelector(".ft-approval-dismiss,.ft-approval-x")?.addEventListener("click", () => root.remove());
  }

  function renderRejectedNotice() {
    document.querySelector("[data-account-rejected-notice]")?.remove();
    const notice = document.createElement("aside");
    notice.dataset.accountRejectedNotice = "true";
    notice.setAttribute("role", "status");
    notice.innerHTML = `<strong>Account access is unavailable</strong><span>This signup is no longer awaiting approval. Contact the administrator if you believe this is a mistake. You can continue learning offline or create a new account.</span><div><a href="${window.FollowTrackConfig.dashboardUrl}?offline=1&state=rejected">Continue offline</a><a href="${window.FollowTrackConfig.signupUrl}">Create account</a></div>`;
    const style = document.createElement("style");
    style.textContent = '[data-account-rejected-notice]{position:fixed;z-index:99998;right:20px;bottom:20px;width:min(420px,calc(100vw - 32px));padding:18px;border:1px solid rgba(239,181,93,.4);border-radius:16px;background:#211c16;color:#fff1d6;box-shadow:0 18px 55px #0008;display:grid;gap:10px;font:13px/1.55 system-ui}[data-account-rejected-notice] span{color:#d5c5aa}[data-account-rejected-notice] div{display:flex;flex-wrap:wrap;gap:10px}[data-account-rejected-notice] a{color:#ffe0a3;font-weight:700;text-decoration:none}@media(max-width:520px){[data-account-rejected-notice]{right:12px;bottom:12px;width:calc(100vw - 24px)}}';
    notice.append(style); document.body.append(notice);
  }

  async function checkApprovalReceipt() {
    let receipt;
    try { receipt = JSON.parse(localStorage.getItem(receiptKey) || "null"); } catch (_) { return; }
    if (!receipt?.token || typeof receipt.token !== "string" || receipt.token.length !== 64) return;
    try {
      const client = auth?.client;
      if (!client) return;
      const { data, error } = await client.rpc("get_signup_approval_status", { p_receipt: receipt.token });
      if (error) throw error;
      const status = data?.status;
      if ((status === "approved" || status === "pending") && status !== lastApprovalNoticeStatus) {
        lastApprovalNoticeStatus = status;
        renderApprovalNotice(status);
      } else if (status === "invalid") {
        localStorage.removeItem(receiptKey);
        localStorage.setItem("ft_account_access_state_v1", "rejected");
        renderRejectedNotice();
      }
    } catch (error) {
      console.warn("Could not check signup approval status:", error);
    }
  }

  async function renderNav() {
    const nav = document.querySelector("[data-public-nav]");
    if (!nav) return;
    try {
      const { data } = await auth.getSession();
      if (data.session) {
        let pending = false;
        try {
          const accessState = await window.FollowTrackAccess?.getCurrentAccess();
          pending = accessState?.account_status === "pending_approval";
        } catch (_) {}
        nav.innerHTML = pending
          ? `<a class="ft-button primary" href="${window.FollowTrackConfig.dashboardUrl}">Continue learning</a><span class="ft-button" aria-label="Account status">Approval pending</span><button class="ft-button" type="button" data-public-signout>Sign out</button>`
          : `<a class="ft-button primary" href="${window.FollowTrackConfig.dashboardUrl}">Open dashboard</a><button class="ft-button" type="button" data-public-signout>Sign out</button>`;
        nav.querySelector("[data-public-signout]")?.addEventListener("click", async () => {
          const button = nav.querySelector("[data-public-signout]");
          if (button) button.disabled = true;
          const result = await auth.signOut();
          if (result?.error) { if (button) button.disabled = false; return; }
          window.location.replace(window.FollowTrackConfig.landingUrl);
        });
      } else {
        nav.innerHTML = `<a class="ft-button" href="${window.FollowTrackConfig.loginUrl}">Sign in</a><a class="ft-button primary" href="${window.FollowTrackConfig.signupUrl}">Sign up</a><a class="ft-button" href="${window.FollowTrackConfig.dashboardUrl}?offline=1">Continue offline</a>`;
        if (localStorage.getItem(receiptKey)) void checkApprovalReceipt();
      }
    } catch (_) {
    } finally {
      document.documentElement.classList.remove("ft-loading");
      if (document.body) document.body.classList.remove("ft-loading");
    }
  }
  renderNav();
  window.addEventListener("followtrack:auth", event => { if (["SIGNED_OUT","SIGNED_IN"].includes(event.detail?.event)) void renderNav(); });
  if (localStorage.getItem("ft_account_access_state_v1") === "rejected") renderRejectedNotice();
  void checkApprovalReceipt();
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) void checkApprovalReceipt();
  });
  window.setInterval(() => {
    if (!document.hidden) void checkApprovalReceipt();
  }, 60000);
})();