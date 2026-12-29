(function () {
  "use strict";
  const page = document.documentElement.dataset.ftPage;
  const config = window.FollowTrackConfig;
  const auth = window.FollowTrackAuth;
  const access = window.FollowTrackAccess;
  if (!page) return;

  function redirect(url) {
    window.location.replace(url);
  }

  function hasPendingShareImport() {
    return (page === "login" || page === "signup")
      && window.FollowTrackShareImport
      && Boolean(window.FollowTrackShareImport.getPendingCode());
  }

  function markAuthenticated() {
    document.documentElement.dataset.ftAuthResolved = "ready";
  }

  function markUnauthenticated(message) {
    if (message && page === "login") {
      const params = new URLSearchParams(window.location.search);
      params.set("message", message);
      window.history.replaceState(null, "", `${window.location.pathname}?${params}${window.location.hash}`);
    }
    document.documentElement.dataset.authState = "unauthenticated";
    document.documentElement.classList.remove("ft-loading");
    if (document.body) document.body.classList.remove("ft-loading");
  }

  async function resolveSignedInDestination() {
    const currentAccess = await access.getCurrentAccess();
    if (currentAccess.available === false) return config.dashboardUrl;
    if (currentAccess.account_status === "pending_approval") return config.dashboardUrl;
    if (currentAccess.is_active !== true) {
      const reason = currentAccess.reason || "This account is currently unable to sign in.";
      if (page === "dashboard") {
        try {
          const userId = (await auth.getUser()).data?.user?.id;
          const saved = userId ? localStorage.getItem("followTrack_localOnly_v1:" + userId) : null;
          if (saved) localStorage.setItem("followTrack_guest_v1:offline-local-track", saved);
        } catch (_) {}
        await auth.signOut();
        redirect("/pages/app/dashboard.html?offline=1&message=" + encodeURIComponent(reason + " Your offline learning is still available on this device."));
      } else {
        await auth.signOut();
        markUnauthenticated(reason);
      }
      return null;
    }
    return access.destinationFor(currentAccess, config);
  }

  auth.init().then(async ({ data, error }) => {
    if (error) {
      if (page === "dashboard" || page === "admin") redirect(`${config.loginUrl}?message=${encodeURIComponent("Sign in again to continue.")}`);
      return;
    }
    const session = data.session;
    if (page === "dashboard" || page === "admin") {
      if (!session) {
        const params = new URLSearchParams(window.location.search);
        const guestCode = params.get("import") || "";
        const validOfflineRoute = page === "dashboard" && params.get("offline") === "1";
        const validGuestRoute = page === "dashboard" && params.get("guest") === "1" && /^[0-9A-Za-z]{8}$/.test(guestCode);
        const validLocalRoute = validOfflineRoute || validGuestRoute;
        if (validLocalRoute) {
          markAuthenticated();
          document.documentElement.dataset.authState = validOfflineRoute ? "offline" : "guest";
          return;
        }
        const intended = page === "dashboard"
          ? `${window.location.pathname}${window.location.search}${window.location.hash}`
          : null;
        redirect(intended ? `${config.loginUrl}?return=${encodeURIComponent(intended)}` : config.loginUrl);
      } else {
        // The dashboard performs its own account validation and RLS-protected
        // data bootstrap. Do not hold the entire page behind a second access RPC
        // here; that duplicates the dashboard bootstrap and can leave ft-loading
        // visible while the actual app is already able to render.
        if (page === "dashboard") {
          markAuthenticated();
        } else {
          const destination = await resolveSignedInDestination();
          if (!destination) return;
          if (destination !== config.adminUrl) {
            redirect(config.dashboardUrl);
            return;
          }
          markAuthenticated();
        }
        if (page === "dashboard" && session.user?.id && auth?.client) {
          const noticeClient = auth.client;
          noticeClient.channel("follow-track-account-decision-" + session.user.id)
            .on("postgres_changes", { event: "INSERT", schema: "public", table: "account_event_notices", filter: "user_id=eq." + session.user.id }, async payload => {
              if (payload.new?.event_type !== "account_disapproved") return;
              const message = payload.new.message || "Your account was not approved. Please contact the administrator. You can continue with your offline learning data.";
              try {
                localStorage.setItem("ft_account_access_state_v1", "rejected");
                localStorage.removeItem("ft_signup_approval_receipt_v1");
                sessionStorage.removeItem("ft_signup_approval_receipt_v1");
                const localKey = "followTrack_localOnly_v1:" + session.user.id;
                const localSnapshot = localStorage.getItem(localKey);
                if (localSnapshot) localStorage.setItem("followTrack_guest_v1:offline-local-track", localSnapshot);
              } catch (_) {}
              await auth.signOut();
              window.location.replace("/pages/app/dashboard.html?offline=1&state=rejected&message=" + encodeURIComponent(message + " Your offline learning is still available on this device."));
            }).subscribe();
        }
      }
    } else if (page === "landing" || page === "login" || page === "signup" || page === "forgot") {
      const recoveryMarker = `${window.location.search}${window.location.hash}`;
      const isRecovery = page === "login" && /(?:^|[&#?&])(?:type=recovery|error_description=recovery)/.test(recoveryMarker);
      if (session && !isRecovery) {
        const destination = await resolveSignedInDestination();
        if (destination && hasPendingShareImport()) {
          document.documentElement.dataset.authState = "authenticated";
          document.documentElement.classList.remove("ft-loading");
          if (document.body) document.body.classList.remove("ft-loading");
          return;
        }
        if (destination) redirect(destination);
      } else {
        document.documentElement.dataset.authState = "unauthenticated";
        document.documentElement.classList.remove("ft-loading");
        if (document.body) document.body.classList.remove("ft-loading");
      }
    }
  }).catch(() => {
    if (page === "dashboard" || page === "admin") {
      redirect(`${config.loginUrl}?message=${encodeURIComponent("Could not verify account access. Try again.")}`);
    } else {
      markUnauthenticated(page === "login"
        ? "Could not verify account access. Please sign in again."
        : null);
    }
  });

  window.addEventListener("followtrack:auth", event => {
    const { event: authEvent, session } = event.detail;
    if (!session && ["SIGNED_OUT", "USER_DELETED"].includes(authEvent)) {
      if (page === "dashboard") {
        if (new URLSearchParams(window.location.search).get("offline") !== "1") redirect(config.dashboardUrl + "?offline=1");
        return;
      }
      if (page === "admin") redirect(config.loginUrl);
    }
  });

  if (page === "dashboard" || page === "admin") {
    window.setInterval(async () => {
      if (document.hidden || document.documentElement.dataset.ftAuthResolved !== "ready") return;
      try {
        const currentAccess = await access.getCurrentAccess({ refresh: true });
        if (currentAccess.account_status === "pending_approval") return;
        if (currentAccess.is_active !== true) {
          await auth.signOut();
          redirect(`${config.loginUrl}?message=${encodeURIComponent(currentAccess.reason || "This account is currently unable to sign in.")}`);
        } else if (page === "admin" && currentAccess.role !== "super_admin") {
          redirect(config.dashboardUrl);
        }
      } catch (error) {
        // A temporary network failure is not evidence that the session is invalid.
        // Keep the current workspace/session and retry on the next scheduled check.
        console.warn("Could not revalidate account access; retaining the current session:", error);
      }
    }, 60000);
  }
})();
