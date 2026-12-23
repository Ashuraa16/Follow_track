(function () {
  "use strict";
  const client = window.FollowTrackAuth.client;
  let mode = document.documentElement.dataset.ftAuthMode;
  const form = document.querySelector("[data-auth-form]");
  if (!form) return;
  const submit = form.querySelector("[type='submit']");
  const error = document.querySelector("[data-auth-error]");
  let pendingAvatarDataUrl = null;
  let shareImportPromise = null;
  let resumingShareImport = false;
  let signupCompleted = false;

  async function prepareAvatar(file) {
    if (!["image/jpeg", "image/png", "image/webp"].includes(file.type)) {
      showError("Choose a JPG, PNG or WebP image.");
      return;
    }
    if (file.size > 8 * 1024 * 1024) {
      showError("Choose an image smaller than 8 MB.");
      return;
    }
    const url = URL.createObjectURL(file);
    try {
      const image = await new Promise((resolve, reject) => {
        const img = new Image();
        img.onload = () => resolve(img);
        img.onerror = reject;
        img.src = url;
      });
      const size = 512;
      const canvas = document.createElement("canvas");
      canvas.width = size;
      canvas.height = size;
      const context = canvas.getContext("2d");
      const scale = Math.max(size / image.width, size / image.height);
      const width = image.width * scale;
      const height = image.height * scale;
      context.beginPath();
      context.arc(size / 2, size / 2, size / 2, 0, Math.PI * 2);
      context.clip();
      context.drawImage(image, (size - width) / 2, (size - height) / 2, width, height);
      pendingAvatarDataUrl = canvas.toDataURL("image/jpeg", 0.92);
      const preview = form.querySelector("[data-signup-avatar-preview]");
      preview.style.backgroundImage = `url("${pendingAvatarDataUrl}")`;
      preview.textContent = "";
      form.querySelector("[data-signup-avatar-button]").textContent = "Replace profile picture";
      showError("Profile picture ready.", true);
    } catch (_) {
      showError("That image could not be opened.");
    } finally {
      URL.revokeObjectURL(url);
    }
  }

  const avatarInput = form.querySelector("[data-signup-avatar-file]");
  const avatarButton = form.querySelector("[data-signup-avatar-button]");
  if (avatarButton && avatarInput) {
    avatarButton.addEventListener("click", () => avatarInput.click());
    avatarInput.addEventListener("change", () => {
      const file = avatarInput.files?.[0];
      if (file) void prepareAvatar(file);
    });
  }

  const nameInput = form.querySelector('[name="name"]');
  if (nameInput) {
    nameInput.addEventListener("input", () => {
      const preview = form.querySelector("[data-signup-avatar-preview]");
      if (preview && !pendingAvatarDataUrl) {
        preview.textContent = nameInput.value.trim().charAt(0).toUpperCase() || "N";
      }
    });
  }

  async function dataUrlToBlob(dataUrl) {
    const response = await fetch(dataUrl);
    return response.blob();
  }

  async function uploadSignupAvatar(session) {
    if (!pendingAvatarDataUrl || !session?.user?.id) return false;
    const blob = await dataUrlToBlob(pendingAvatarDataUrl);
    const path = `${session.user.id}/avatar.jpg`;
    const { error: uploadError } = await client.storage
      .from("learning-quest-avatars")
      .upload(path, blob, { upsert: true, contentType: "image/jpeg", cacheControl: "3600" });
    if (uploadError) throw uploadError;
    const { data: urlData, error: urlError } = await client.storage
      .from("learning-quest-avatars")
      .createSignedUrl(path, 60 * 60 * 24 * 365);
    if (urlError || !urlData?.signedUrl) throw new Error("Avatar URL could not be created.");
    const changes = { avatar_url: urlData.signedUrl };
    if (nameInput?.value.trim()) changes.display_name = nameInput.value.trim();
    const { error: profileError } = await client.rpc("update_profile", {
      p_changes: changes
    });
    if (profileError) throw profileError;
    sessionStorage.removeItem("ft_pending_signup_avatar");
    return true;
  }

  const approvalReceiptKey = "ft_signup_approval_receipt_v1";
  function createApprovalReceipt() {
    const bytes = new Uint8Array(32);
    crypto.getRandomValues(bytes);
    const token = Array.from(bytes, value => value.toString(16).padStart(2, "0")).join("");
    return crypto.subtle.digest("SHA-256", new TextEncoder().encode(token)).then(hash => ({
      token,
      hash: Array.from(new Uint8Array(hash), value => value.toString(16).padStart(2, "0")).join("")
    }));
  }

  function showError(message, success = false) {
    error.textContent = message;
    error.classList.toggle("success", success);
  }

  const initialMessage = new URLSearchParams(window.location.search).get("message");
  if (initialMessage) showError(initialMessage);

  function pendingShareCode() {
    const direct = window.FollowTrackShareImport?.getPendingCode() || null;
    if (direct) return direct;
    try {
      const prefix = "followTrack_guest_v1:";
      const guestSnapshots = Object.keys(window.localStorage)
        .filter(key => key.startsWith(prefix))
        .map(key => {
          try { return JSON.parse(window.localStorage.getItem(key) || "null"); } catch (_) { return null; }
        })
        .filter(snapshot => /^[0-9A-Za-z]{8}$/.test(snapshot?.shareCode || ""))
        .sort((left, right) => Number(right.savedAt || 0) - Number(left.savedAt || 0));
      const code = guestSnapshots[0]?.shareCode;
      if (code) window.FollowTrackShareImport?.rememberCode(code);
      return code || null;
    } catch (_) {
      return null;
    }
  }

  function preserveImportOnAuthLinks() {
    const code = pendingShareCode();
    if (!code) return;
    document.querySelectorAll(".auth-links a").forEach(link => {
      const url = new URL(link.href, window.location.origin);
      if (!/(?:^|\/)pages\/auth\/(?:login|signup)\.html$/.test(url.pathname)) return;
      url.searchParams.set("import", code);
      link.href = `${url.pathname}${url.search}${url.hash}`;
    });
  }

  function importFailureMessage(importError) {
    if (importError?.code === "P0002" || /shared track is no longer available|share link is invalid/i.test(String(importError?.message || ""))) {
      return "This share link is invalid, inactive, or has been revoked.";
    }
    return "Your account is signed in, but this track could not be imported. Try again.";
  }

  function importPendingShareTrack() {
    const code = pendingShareCode();
    if (!code) return Promise.resolve(null);
    if (shareImportPromise) return shareImportPromise;
    shareImportPromise = (async () => {
      try {
        if (!window.FollowTrackShareImport) throw new Error("The shared-track import service is unavailable.");
        return await window.FollowTrackShareImport.importTrack(code);
      } catch (importError) {
        const wrapped = new Error(importError?.message || "Shared-track import failed.");
        wrapped.code = importError?.code;
        wrapped.isShareImport = true;
        throw wrapped;
      }
    })().finally(() => {
      shareImportPromise = null;
    });
    return shareImportPromise;
  }

  async function resumePendingShareImport() {
    if (!["login", "signup"].includes(mode) || !pendingShareCode()) return;
    const hadShareImport = Boolean(pendingShareCode());
    if (resumingShareImport) return;
    const recoveryMarker = `${window.location.search}${window.location.hash}`;
    if (mode === "login" && /(?:^|[&#?&])(?:type=recovery|error_description=recovery)/.test(recoveryMarker)) return;

    let data;
    try {
      const result = await client.auth.getSession();
      if (result.error) throw result.error;
      data = result.data;
    } catch (sessionError) {
      console.error("Could not check the current sign-in session:", sessionError);
      showError("Could not check your sign-in session. Refresh the page and try again.");
      return;
    }
    if (!data.session) return;

    if (resumingShareImport) return;
    resumingShareImport = true;
    submit.disabled = true;
    showError("Checking account access…", true);
    try {
      const currentAccess = await window.FollowTrackAccess.getCurrentAccess();
      if (currentAccess.available === false) {
        showError("Admin access is not configured yet. Continuing to the learner dashboard.", true);
      } else if (currentAccess.account_status === "pending_approval") {
        window.location.replace("/pages/app/dashboard.html");
        return;
      } else if (currentAccess.is_active !== true) {
        await window.FollowTrackAuth.signOut();
        throw new Error(currentAccess.reason || "This account is currently unable to sign in.");
      }
      let shareImportFailed = false;
      if (pendingShareCode()) {
        showError("Checking your shared track…", true);
        try {
          await importPendingShareTrack();
        } catch (importError) {
          // A pending shared-track import is optional. It must never prevent a valid
          // account sign-in or block the learner from reaching their dashboard.
          shareImportFailed = true;
          console.warn("Shared track import deferred; continuing to the dashboard:", importError);
        }
      }
      try { localStorage.removeItem("ft_account_access_state_v1"); } catch (_) {}
      const destination = window.FollowTrackAccess.destinationFor(currentAccess, window.FollowTrackConfig);
      if (shareImportFailed) {
        const target = new URL(destination, window.location.origin);
        target.searchParams.set("shareImport", "pending");
        window.location.replace(target.toString());
        return;
      }
      showError(hadShareImport ? "Shared track copy created. If track approval is required, it will appear after administrator review. Opening your workspace." : "Sign-in successful. Opening your workspace.", true);
      window.location.replace(destination);
    } catch (importError) {
      console.error("Could not resume the shared-track import:", importError);
      // A share import is optional; an already-authenticated learner must still
      // reach the dashboard if the share link is unavailable or importing is paused.
      window.location.replace("/pages/app/dashboard.html?shareImport=pending");
      return;
    } finally {
      submit.disabled = false;
      resumingShareImport = false;
    }
  }

  preserveImportOnAuthLinks();

  function passwordVisible(input, button) {
    const visible = input.type === "text";
    input.type = visible ? "password" : "text";
    button.textContent = visible ? "Show" : "Hide";
  }

  form.querySelectorAll("[data-password-toggle]").forEach(button => {
    button.addEventListener("click", () => {
      const input = form.querySelector(button.dataset.passwordToggle);
      if (input) passwordVisible(input, button);
    });
  });

  if (mode === "login") {
    window.addEventListener("followtrack:auth", event => {
      if (event.detail.event !== "PASSWORD_RECOVERY") return;
      mode = "recovery";
      document.querySelector("#auth-title").textContent = "Choose a new password";
      document.querySelector("#auth-description").textContent = "Enter and confirm your new password.";
      const confirm = document.querySelector("[data-recovery-confirm]");
      if (confirm) confirm.hidden = false;
      submit.textContent = "Update password";
      const emailInput = form.querySelector('[name="email"]');
      if (emailInput) {
        emailInput.closest("label").hidden = true;
      }
    });
  }

  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (submit.disabled) return;
    submit.disabled = true;
    showError("");
    const email = form.querySelector('[name="email"]')?.value.trim();
    const identifier = email;
    const password = form.querySelector('[name="password"]')?.value || "";

    if (mode === "login") {
      if (!identifier) { submit.disabled = false; showError("Enter your email address or username."); form.querySelector('[name="email"]')?.focus(); return; }
      if (!password) { submit.disabled = false; showError("Enter your password."); form.querySelector('[name="password"]')?.focus(); return; }
    }
    if (mode === "signup") {
      const name = form.querySelector('[name="name"]')?.value.trim();
      const username = form.querySelector('[name="username"]')?.value.trim().toLowerCase();
      if (!name) { submit.disabled = false; showError("Enter your name."); form.querySelector('[name="name"]')?.focus(); return; }
      if (!username) { submit.disabled = false; showError("Choose a username."); form.querySelector('[name="username"]')?.focus(); return; }
      if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username)) { submit.disabled = false; showError("Username must be 3–30 characters using letters, numbers, dots, underscores or hyphens."); form.querySelector('[name="username"]')?.focus(); return; }
      if (!email) { submit.disabled = false; showError("Enter your email address."); form.querySelector('[name="email"]')?.focus(); return; }
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) { submit.disabled = false; showError("Enter a valid email address, for example name@example.com."); form.querySelector('[name="email"]')?.focus(); return; }
      if (!password || password.length < 8) { submit.disabled = false; showError("Use a password with at least 8 characters."); form.querySelector('[name="password"]')?.focus(); return; }
    }

    try {
      if (mode === "recovery") {
        const confirmPassword = form.querySelector('[name="confirm_password"]')?.value || "";
        if (password !== confirmPassword) throw new Error("The new passwords do not match.");
        const { error: authError } = await client.auth.updateUser({ password });
        if (authError) throw authError;
        await importPendingShareTrack();
        showError("Password updated. Redirecting to your dashboard.", true);
        window.setTimeout(() => window.location.replace("/pages/app/dashboard.html"), 500);
      } else if (mode === "login") {
        let data, authError;
        if (identifier.includes("@")) {
          const result = await client.auth.signInWithPassword({ email: identifier, password });
          data = result.data;
          authError = result.error;
        } else {
          const result = await client.functions.invoke("username-auth", { body: { username: identifier, password } });
          if (result.error) throw result.error;
          if (!result.data?.session) throw new Error("Sign-in did not create a valid session.");
          const sessionResult = await client.auth.setSession({ access_token: result.data.session.access_token, refresh_token: result.data.session.refresh_token });
          data = sessionResult.data;
          authError = sessionResult.error;
        }
        if (authError) throw authError;
        if (!data.session) throw new Error("Sign-in did not create a valid session.");
        let currentAccess;
        try {
          currentAccess = await window.FollowTrackAccess.getCurrentAccess();
        } catch (_) {
          await window.FollowTrackAuth.signOut();
          throw new Error("Could not verify account access. Try again.");
        }
        if (currentAccess.available === false) {
          showError("Admin access is not configured yet. Continuing to the learner dashboard.", true);
        } else if (currentAccess.account_status === "pending_approval") {
          window.location.replace("/pages/app/dashboard.html");
          return;
        } else if (currentAccess.is_active !== true) {
          await window.FollowTrackAuth.signOut();
          throw new Error(currentAccess.reason || "This account is currently unable to sign in.");
        }
        try { localStorage.removeItem(approvalReceiptKey); } catch (_) {}
        let shareImportFailed = false;
        if (pendingShareCode()) {
          try {
            await importPendingShareTrack();
          } catch (importError) {
            // Preserve the share code for a later retry, but do not turn an
            // otherwise successful sign-in into an authentication failure.
            shareImportFailed = true;
            console.warn("Shared track import deferred; continuing sign-in:", importError);
          }
        }
        const params = new URLSearchParams(window.location.search);
        let destination = window.FollowTrackAccess.destinationFor(currentAccess, window.FollowTrackConfig);
        if (params.has("return")) {
          try {
            const url = new URL(params.get("return"), window.location.origin);
            if (currentAccess.role !== "super_admin"
              && url.origin === window.location.origin
              && /(?:^|\/)pages\/app\/dashboard\.html$/.test(url.pathname)) {
              destination = `${url.pathname}${url.search}${url.hash}`;
            }
          } catch (_) {}
        }
        if (shareImportFailed) {
          const target = new URL(destination, window.location.origin);
          target.searchParams.set("shareImport", "pending");
          window.location.replace(target.toString());
          return;
        }
        window.location.replace(destination);
      } else if (mode === "signup") {
        const name = form.querySelector('[name="name"]')?.value.trim();
        const username = form.querySelector('[name="username"]')?.value.trim().toLowerCase();
        if (!name) throw new Error("Enter your name.");
        if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username)) throw new Error("Username must be 3–30 characters using letters, numbers, dots, underscores or hyphens.");
        const { data: available, error: usernameError } = await client.rpc("check_username_available", { p_username: username });
        if (usernameError) throw new Error("Could not verify username availability.");
        if (available === false) throw new Error("That username is already taken.");
        const approvalReceipt = await createApprovalReceipt();
        const emailRedirect = new URL("/pages/auth/login.html", window.location.origin);
        const importCode = pendingShareCode();
        if (importCode) emailRedirect.searchParams.set("import", importCode);
        const { data, error: authError } = await client.auth.signUp({
          email,
          password,
          options: {
            emailRedirectTo: emailRedirect.toString(),
            data: { display_name: name, username, approval_receipt_hash: approvalReceipt.hash }
          }
        });
        if (authError) throw authError;
        pendingAvatarDataUrl = null;
        signupCompleted = true;
        let approvalReminderSaved = true;
        try {
          localStorage.removeItem("ft_account_access_state_v1");
          localStorage.setItem(approvalReceiptKey, JSON.stringify({ token: approvalReceipt.token, createdAt: new Date().toISOString() }));
        } catch (_) { approvalReminderSaved = false; }
        form.reset();
        if (data.session) {
          showError("Account created. Your workspace is opening in local-only mode while Super Admin approval is pending.", true);
          window.location.replace("/pages/app/dashboard.html");
          return;
        }
        showError(approvalReminderSaved
          ? "Account created successfully. Your account is waiting for Super Admin approval. If email verification is requested, confirm your email too. This browser will show a notification when access is approved; return here using the same browser."
          : "Account created, but this browser could not save the approval reminder. You can sign in later with your credentials to check access; if access is still pending, wait for Super Admin approval.",
          true);
        const avatarPreview = form.querySelector("[data-signup-avatar-preview]");
        if (avatarPreview) { avatarPreview.style.backgroundImage = ""; avatarPreview.textContent = "N"; }
        const avatarChoice = form.querySelector("[data-signup-avatar-button]");
        if (avatarChoice) avatarChoice.textContent = "Choose profile picture";
        submit.textContent = "Account submitted";
        submit.disabled = true;
      } else if (mode === "forgot") {
        const { error: authError } = await client.auth.resetPasswordForEmail(email, {
          redirectTo: `${window.location.origin}/pages/auth/login.html`
        });
        if (authError) throw authError;
        showError("If an account exists for that address, a recovery link has been sent.", true);
      }
    } catch (authError) {
      const message = String(authError?.message || "");
      if (/rate.?limit|too many/i.test(message) || authError?.status === 429) {
        showError("Sign-up emails are temporarily limited. Wait a few minutes, then try again.");
      } else
      if (/invalid login credentials/i.test(message)) showError("Email/username or password is incorrect.");
      else if (/awaiting administrator approval/i.test(message)) showError("Your account is awaiting Super Admin approval. You can use the local-only dashboard while you wait.");
      else if (/email not confirmed/i.test(message)) showError("Confirm your email before signing in.");
      else if (/already registered|user already exists/i.test(message)) showError("An account with this email already exists.");
      else if (/weak password|password.*short/i.test(message)) showError("Use a stronger password with at least 8 characters.");
      else if (/network|fetch/i.test(message)) showError("Network connection failed. Check your connection and try again.");
      else if (authError?.code === "P0002" || /shared track is no longer available|share link is invalid/i.test(message)) {
        showError("This share link is invalid, inactive, or has been revoked.");
      }
      else if (authError?.isShareImport) showError(importFailureMessage(authError));
      else if (/Database error|unexpected_failure|signup blocked/i.test(message) || authError?.status === 500) {
        showError("Account setup failed in the database. Please try again shortly.");
      }
      else showError(mode === "forgot" ? "Could not send the recovery email. Try again." : "The request could not be completed. Try again.");
    } finally {
      submit.disabled = signupCompleted;
    }
  });

  window.addEventListener("followtrack:auth", event => {
    if (event.detail.session && event.detail.event === "SIGNED_IN") {
      void resumePendingShareImport();
    }
  });
  void resumePendingShareImport();
})();
