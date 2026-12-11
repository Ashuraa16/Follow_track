(function () {
  "use strict";
  const auth = window.FollowTrackAuth;
  async function renderNav() {
    const nav = document.querySelector("[data-public-nav]");
    if (!nav) return;
    try {
      const { data } = await auth.getSession();
      if (data.session) {
        nav.innerHTML = `<a class="ft-button primary" href="/pages/app/dashboard.html">Open dashboard</a><button class="ft-button" type="button" data-public-signout>Sign out</button>`;
        nav.querySelector("[data-public-signout]").addEventListener("click", async () => {
          await auth.signOut();
          window.location.replace("/index.html");
        });
      } else {
        nav.innerHTML = `<a class="ft-button" href="/pages/auth/login.html">Sign in</a><a class="ft-button primary" href="/pages/auth/signup.html">Sign up</a>`;
      }
    } catch (_) {
    } finally {
      document.documentElement.classList.remove("ft-loading");
      if (document.body) document.body.classList.remove("ft-loading");
    }
  }
  renderNav();
})();
