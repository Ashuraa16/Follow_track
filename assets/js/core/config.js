(function () {
  "use strict";
  // GitHub Pages project sites are hosted under /<repository>/; production
  // custom domains are hosted at /. Build every app route from that base.
  const isProjectPages = /(^|\\.)github\\.io$/i.test(window.location.hostname)
    && /^\\/Follow_track(?:\\/|$)/i.test(window.location.pathname);
  const appBase = isProjectPages ? "/Follow_track" : "";
  const appPath = path => appBase + path;
  window.FollowTrackConfig = Object.freeze({
    supabaseUrl: "https://fhgnnmaftduhmojcehfc.supabase.co",
    supabasePublishableKey: "sb_publishable_xf-ijbxauWk7AScki6madw_4vD_xUZu",
    appBase,
    dashboardUrl: appPath("/pages/app/dashboard.html"),
    adminUrl: appPath("/pages/admin/index.html"),
    landingUrl: appPath("/index.html"),
    loginUrl: appPath("/pages/auth/login.html"),
    signupUrl: appPath("/pages/auth/signup.html"),
    forgotPasswordUrl: appPath("/pages/auth/forgot-password.html")
  });
})();
