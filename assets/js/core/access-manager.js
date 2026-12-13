(function () {
  "use strict";

  const auth = window.FollowTrackAuth;
  const client = auth.client;
  let cachedUserId = null;
  let cachedAccess = null;
  let pendingAccess = null;
  let pendingUserId = null;
  let generation = 0;

  async function getCurrentAccess(options = {}) {
    const { data: userData, error: userError } = await auth.getUser();
    if (userError) throw userError;
    if (!userData?.user) throw new Error("A signed-in user is required.");

    if (!options.refresh && cachedUserId === userData.user.id && cachedAccess) return cachedAccess;
    if (pendingAccess && pendingUserId === userData.user.id) return pendingAccess;

    const userId = userData.user.id;
    const requestGeneration = generation;
    const request = (async () => {
      const { data, error } = await client.rpc("get_my_access");
      if (error) throw error;
      if (!data || typeof data !== "object" || typeof data.is_active !== "boolean") {
        throw new Error("Account access information is unavailable.");
      }
      if (requestGeneration === generation) {
        cachedUserId = userId;
        cachedAccess = { ...data, available: true };
      }
      return { ...data, available: true };
    })();
    pendingAccess = request;
    pendingUserId = userId;

    try {
      return await request;
    } finally {
      if (pendingAccess === request) {
        pendingAccess = null;
        pendingUserId = null;
      }
    }
  }

  function invalidate() {
    generation += 1;
    cachedUserId = null;
    cachedAccess = null;
    pendingAccess = null;
    pendingUserId = null;
  }

  function destinationFor(access, config) {
    if (access?.available !== true || access?.is_active !== true) return null;
    return access.role === "super_admin" ? config.adminUrl : config.dashboardUrl;
  }

  window.addEventListener("followtrack:auth", invalidate);
  window.FollowTrackAccess = Object.freeze({
    getCurrentAccess,
    destinationFor,
    invalidate
  });
})();
