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

  function markGuest() {
    document.documentElement.dataset.ftAuthResolved = "guest";
    document.documentElement.dataset.authState = "guest";
    document.documentElement.classList.remove("ft-loading");
    if (document.body) document.body.classList.remove("ft-loading");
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
    if (currentAccess.is_active !== true) {
      await auth.signOut();
      markUnauthenticated(currentAccess.reason || "This account is currently unable to sign in.");
      return null;
    }
    return access.destinationFor(currentAccess, config);
  }

  auth.init().then(async ({ data, error }) => {
    if (error) {
      if (page === "dashboard") { markGuest(); return; }
      if (page === "admin") redirect(`${config.loginUrl}?message=${encodeURIComponent("Sign in again to continue.")}`);
      return;
    }
    const session = data.session;
    if (page === "dashboard" || page === "admin") {
      if (!session) {
        if (page === "dashboard") { markGuest(); return; }
        redirect(config.loginUrl);
      } else {
        const destination = await resolveSignedInDestination();
        if (!destination) return;
        if (page === "admin" && destination !== config.adminUrl) {
          redirect(config.dashboardUrl);
          return;
        }
        markAuthenticated();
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
    if (page === "dashboard") {
      markGuest();
    } else if (page === "admin") {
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
      if (page === "dashboard") markGuest();
      if (page === "admin") redirect(config.loginUrl);
    }
  });

  if (page === "dashboard" || page === "admin") {
    window.setInterval(async () => {
      if (document.hidden || document.documentElement.dataset.ftAuthResolved !== "ready"
        || (page === "dashboard" && document.documentElement.dataset.authState === "guest")) return;
      try {
        const currentAccess = await access.getCurrentAccess({ refresh: true });
        if (currentAccess.is_active !== true) {
          await auth.signOut();
          redirect(`${config.loginUrl}?message=${encodeURIComponent(currentAccess.reason || "This account is currently unable to sign in.")}`);
        } else if (page === "admin" && currentAccess.role !== "super_admin") {
          redirect(config.dashboardUrl);
        }
      } catch (error) {
        console.error("Could not revalidate account access:", error);
        await auth.signOut();
        redirect(`${config.loginUrl}?message=${encodeURIComponent("Could not verify account access. Sign in again.")}`);
      }
    }, 60000);
  }
})();
