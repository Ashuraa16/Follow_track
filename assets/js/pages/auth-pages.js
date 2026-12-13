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
  let turnstileWidgetId = null;
  let turnstileToken = "";
  let registrationSubmitted = false;
  let resumingShareImport = false;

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

  function showError(message, success = false) {
    error.textContent = message;
    error.classList.toggle("success", success);
  }

  function mountRegistrationCaptcha() {
    if (mode !== "signup") return;
    const siteKey = window.FollowTrackConfig?.turnstileSiteKey || "";
    const container = form.querySelector("[data-turnstile-widget]");
    const status = form.querySelector("[data-turnstile-status]");
    if (!siteKey) {
      if (status) status.textContent = "Registration security verification is not configured yet.";
      submit.disabled = true;
      return;
    }
    if (!window.turnstile || !container) {
      if (status) status.textContent = "Security verification could not load. Refresh the page to retry.";
      submit.disabled = true;
      return;
    }
    try {
      turnstileWidgetId = window.turnstile.render(container, {
        sitekey: siteKey,
        callback(token) {
          turnstileToken = token;
          if (status) status.textContent = "Security verification complete.";
        },
        "expired-callback"() {
          turnstileToken = "";
          if (status) status.textContent = "Security verification expired. Complete it again.";
        },
        "error-callback"() {
          turnstileToken = "";
          if (status) status.textContent = "Security verification failed to load. Refresh the page and retry.";
        }
      });
      submit.disabled = false;
    } catch (_) {
      if (status) status.textContent = "Security verification could not be initialized.";
      submit.disabled = true;
    }
  }

  mountRegistrationCaptcha();


  const initialMessage = new URLSearchParams(window.location.search).get("message");
  if (initialMessage) showError(initialMessage);

  function pendingShareCode() {
    return window.FollowTrackShareImport?.getPendingCode() || null;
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
    if (importError?.code === "42501" || /not assigned|Super Admin to grant access/i.test(String(importError?.message || ""))) {
      return "This track is not assigned to your account. Ask the Super Admin to grant access; the share code cannot bypass track permissions.";
    }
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
      } else if (currentAccess.is_active !== true) {
        await window.FollowTrackAuth.signOut();
        throw new Error(currentAccess.reason || "This account is currently unable to sign in.");
      }
      showError("Importing the shared track…", true);
      await importPendingShareTrack();
      const destination = window.FollowTrackAccess.destinationFor(currentAccess, window.FollowTrackConfig);
      showError("Track access confirmed. Opening your workspace.", true);
      window.location.replace(destination);
    } catch (importError) {
      console.error("Could not resume the shared-track import:", importError);
      showError(importError?.message || importFailureMessage(importError));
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
    const password = form.querySelector('[name="password"]')?.value || "";

    if (mode === "login") {
      if (!email) { submit.disabled = false; showError("Enter your email address."); form.querySelector('[name="email"]')?.focus(); return; }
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
        const { data, error: authError } = await client.auth.signInWithPassword({ email, password });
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
        } else if (currentAccess.is_active !== true) {
          await window.FollowTrackAuth.signOut();
          throw new Error(currentAccess.reason || "This account is currently unable to sign in.");
        }
        await importPendingShareTrack();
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
        window.location.replace(destination);
      } else if (mode === "signup") {
        const name = form.querySelector('[name="name"]')?.value.trim() || "";
        const username = form.querySelector('[name="username"]')?.value.trim().toLowerCase() || "";
        const requestNote = form.querySelector('[name="request_note"]')?.value.trim() || "";
        const captchaToken = turnstileToken || (
          turnstileWidgetId !== null && window.turnstile
            ? window.turnstile.getResponse(turnstileWidgetId)
            : ""
        );
        if (!name) throw new Error("Enter your name.");
        if (name.length < 2 || name.length > 80) throw new Error("Name must be between 2 and 80 characters.");
        if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username)) {
          throw new Error("Username must be 3–30 characters using letters, numbers, dots, underscores or hyphens.");
        }
        if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
          throw new Error("Enter a valid email address.");
        }
        if (requestNote.length > 500) throw new Error("The optional note must be 500 characters or fewer.");
        if (!window.FollowTrackConfig?.turnstileSiteKey || !captchaToken) {
          throw new Error("Complete the security verification before submitting your request.");
        }

        const { data: requestResult, error: requestError } = await client.functions.invoke(
          "registration-request",
          {
            body: {
              display_name: name,
              username,
              email,
              request_note: requestNote,
              turnstile_token: captchaToken
            }
          }
        );
        if (requestError) {
          let serverMessage = requestResult?.error;
          if (!serverMessage && requestError.context && typeof requestError.context.clone === "function") {
            try {
              const responseBody = await requestError.context.clone().json();
              serverMessage = responseBody?.error || responseBody?.message;
            } catch {
              // Keep the SDK error if the response body is not JSON.
            }
          }
          throw new Error(serverMessage || requestError.message || "Registration request failed.");
        }
        if (requestResult?.submitted !== true) {
          throw new Error(requestResult?.error || "The registration request could not be completed.");
        }

        registrationSubmitted = true;
        const importCode = pendingShareCode();
        showError(
          importCode
            ? "Your request has been received. If approved, you will receive an invitation. Your shared track will remain ready to import after you sign in."
            : "Your request has been received. If approved, you will receive a secure invitation email. No account is created until approval.",
          true
        );
        submit.textContent = "Request submitted";
        form.querySelectorAll("input, textarea").forEach(field => { field.disabled = true; });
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
      if (/invalid login credentials/i.test(message)) showError("Email or password is incorrect.");
      else if (/email not confirmed/i.test(message)) showError("Confirm your email before signing in.");
      else if (/already registered|user already exists/i.test(message)) showError("An account with this email already exists.");
      else if (/weak password|password.*short/i.test(message)) showError("Use a stronger password with at least 8 characters.");
      else if (/network|fetch/i.test(message)) showError("Network connection failed. Check your connection and try again.");
      else if (/security verification|captcha|turnstile/i.test(message)) showError(message);
      else if (authError?.code === "P0002" || /shared track is no longer available|share link is invalid/i.test(message)) {
        showError("This share link is invalid, inactive, or has been revoked.");
      }
      else if (authError?.isShareImport) showError(importFailureMessage(authError));
      else if (/Database error|unexpected_failure|signup blocked/i.test(message) || authError?.status === 500) {
        showError("Account setup failed in the database. Please try again shortly.");
      }
      else showError(mode === "forgot" ? "Could not send the recovery email. Try again." : "The request could not be completed. Try again.");
    } finally {
      if (mode === "signup" && !registrationSubmitted && turnstileWidgetId !== null && window.turnstile) {
        turnstileToken = "";
        try { window.turnstile.reset(turnstileWidgetId); } catch (_) {}
      }
      submit.disabled = registrationSubmitted || (
        mode === "signup" && !window.FollowTrackConfig?.turnstileSiteKey
      );
    }
  });

  window.addEventListener("followtrack:auth", event => {
    if (event.detail.session && event.detail.event === "SIGNED_IN") {
      void resumePendingShareImport();
    }
  });
  void resumePendingShareImport();
})();
