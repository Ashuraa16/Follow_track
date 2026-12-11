(function () {
  "use strict";
  const client = window.FollowTrackSupabase.client;
  let subscription = null;
  let initialized = false;

  function dispatch(event, session) {
    window.dispatchEvent(new CustomEvent("followtrack:auth", { detail: { event, session } }));
  }

  async function init() {
    if (initialized) return client.auth.getSession();
    initialized = true;
    const auth = await client.auth.getSession();
    const subscriptionData = client.auth.onAuthStateChange((event, session) => {
      window.setTimeout(() => dispatch(event, session), 0);
    });
    subscription = subscriptionData.subscription;
    return auth;
  }

  async function signOut() {
    return client.auth.signOut({ scope: "local" });
  }

  window.FollowTrackAuth = Object.freeze({
    client,
    init,
    signOut,
    getSession: () => client.auth.getSession(),
    getUser: () => client.auth.getUser()
  });
})();
