(function () {
  "use strict";

  const auth = window.FollowTrackAuth;
  const form = document.querySelector("[data-invite-form]");
  const description = document.querySelector("[data-invite-description]");
  const status = document.querySelector("[data-invite-status]");
  const message = document.querySelector("[data-invite-message]");
  const loginLink = document.querySelector("[data-invite-login]");
  let session = null;
  let submitting = false;

  function showStatus(text, kind = "error") {
    status.textContent = text;
    status.dataset.kind = kind;
  }

  function fail(text) {
    description.textContent = text;
    form.hidden = true;
    loginLink.hidden = false;
    showStatus(text);
  }

  async function initialize() {
    if (!auth?.client) {
      fail("The account service is unavailable. Refresh this page or contact the Super Admin.");
      return;
    }
    try {
      const { data, error } = await auth.init();
      if (error) throw error;
      session = data?.session || null;
      if (!session?.user?.id) {
        fail("This invitation link is invalid, expired, or already used. Ask the Super Admin to send a new invitation.");
        return;
      }
      const { data: access, error: accessError } = await auth.client.rpc("get_my_access");
      if (accessError) throw accessError;
      if (access?.is_active !== true) {
        await auth.signOut();
        fail(access?.reason || "This account is not active. Contact the Super Admin.");
        return;
      }
      description.textContent = "Invitation verified for " + (session.user.email || "your account") + ". Create a password to finish setting up your account.";
      form.hidden = false;
      status.textContent = "";
    } catch (error) {
      console.error("Invitation verification failed:", error);
      fail("Could not verify this invitation. The link may have expired; contact the Super Admin for a new one.");
    }
  }

  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (submitting || !session) return;
    const password = form.elements.password.value;
    const confirm = form.elements.confirm_password.value;
    message.textContent = "";
    if (password.length < 8) {
      message.textContent = "Use a password with at least 8 characters.";
      return;
    }
    if (password !== confirm) {
      message.textContent = "The passwords do not match.";
      return;
    }

    submitting = true;
    const button = form.querySelector('[type="submit"]');
    button.disabled = true;
    button.textContent = "Saving password…";
    try {
      const { error } = await auth.client.auth.updateUser({ password });
      if (error) throw error;
      description.textContent = "Your password has been created. Your account is ready.";
      form.hidden = true;
      showStatus("Account setup complete. Opening your learning dashboard…", "success");
      window.setTimeout(() => window.location.replace("/pages/app/dashboard.html"), 500);
    } catch (error) {
      console.error("Could not set invited account password:", error);
      message.textContent = error?.message || "Could not save your password. Try again.";
      button.disabled = false;
      button.textContent = "Create password";
      submitting = false;
    }
  });

  void initialize();
})();
