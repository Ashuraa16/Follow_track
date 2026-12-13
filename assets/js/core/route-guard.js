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
    const protectedPage = page === "dashboard" || page === "admin";
    const rejectAccess = async message => {
      await auth.signOut();
      if (protectedPage) {
        redirect(`${config.loginUrl}?message=${encodeURIComponent(message)}`);
      } else {
        markUnauthenticated(message);
      }
      return null;
    };

    if (currentAccess.available !== true) {
      return rejectAccess("Could not verify account access. Please try again.");
    }
    if (currentAccess.is_active !== true) {
      return rejectAccess(currentAccess.reason || "Your account is awaiting Super Admin approval.");
    }

    const destination = access.destinationFor(currentAccess, config);
    if (!destination) {
      return rejectAccess("Could not verify account access. Please try again.");
    }
    return destination;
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
        const validGuestRoute = page === "dashboard"
          && params.get("guest") === "1"
          && /^[0-9A-Za-z]{8}$/.test(guestCode);
        if (validGuestRoute) {
          markAuthenticated();
          document.documentElement.dataset.authState = "guest";
          return;
        }
        const intended = page === "dashboard"
          ? `${window.location.pathname}${window.location.search}${window.location.hash}`
          : null;
        redirect(intended ? `${config.loginUrl}?return=${encodeURIComponent(intended)}` : config.loginUrl);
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
      if (page === "dashboard" || page === "admin") redirect(config.loginUrl);
    }
  });

  if (page === "dashboard" || page === "admin") {
    window.setInterval(async () => {
      if (document.hidden || document.documentElement.dataset.ftAuthResolved !== "ready") return;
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
