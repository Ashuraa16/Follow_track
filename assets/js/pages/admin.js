(function () {
  "use strict";

  const client = window.FollowTrackAuth.client;
  const pageSize = 25;
  const status = document.querySelector("[data-admin-status]");
  const pageTitle = document.querySelector("[data-page-title]");
  const pages = { users: 0, tracks: 0, activity: 0, requests: 0 };
  const totals = { users: 0, tracks: 0, activity: 0 };
  const filters = { users: { search: "", status: "", role: "" }, tracks: { search: "" }, activity: { search: "" }, requests: { search: "", status: "pending_review" } };
  let users = [];
  let tracks = []; 
  let registrationRequests = [];
  let currentUserId = null;
  let activeSuperAdminCount = 0;
  let eligibleSuccessors = [];
  let allActiveUsers = [];
  const selectedUsers = new Map();


  function showMessage(message, kind = "info") {
    status.textContent = message;
    status.dataset.kind = kind;
    status.hidden = !message;
  }

  function clearMessage() {
    showMessage("");
  }

  function createCell(row, value, className) {
    const cell = document.createElement("td");
    if (className) cell.className = className;
    cell.textContent = value == null || value === "" ? "—" : String(value);
    row.append(cell);
    return cell;
  }

  function setEmptyRow(body, columns, message) {
    const row = document.createElement("tr");
    const cell = document.createElement("td");
    cell.colSpan = columns;
    cell.className = "admin-empty";
    cell.textContent = message;
    row.append(cell);
    body.replaceChildren(row);
  }

  function setDirectoryMessage(container, message) {
    container.replaceChildren();
    const note = document.createElement("p");
    note.className = "admin-empty-state";
    note.textContent = message;
    container.append(note);
  }

  function createField(labelText, name, value, options = {}) {
    const label = document.createElement("label");
    label.className = "admin-form-field";
    const caption = document.createElement("span");
    caption.textContent = labelText;
    const control = options.multiline
      ? document.createElement("textarea")
      : options.options
        ? document.createElement("select")
        : document.createElement("input");
    control.name = name;
    if (options.multiline) control.rows = options.rows || 3;
    if (options.options) {
      options.options.forEach(([optionLabel, optionValue]) => {
        control.add(new Option(optionLabel, optionValue));
      });
      control.value = value || "";
    } else {
      if (!options.multiline) control.type = options.type || "text";
      control.value = value == null ? "" : String(value);
    }
    if (options.required) control.required = true;
    if (options.minLength) control.minLength = options.minLength;
    if (options.maxLength) control.maxLength = options.maxLength;
    if (options.placeholder) control.placeholder = options.placeholder;
    if (options.autocomplete) control.autocomplete = options.autocomplete;
    if (options.spellcheck === false) control.spellcheck = false;
    label.append(caption, control);
    return label;
  }

  function createAdminGroup(title, description) {
    const group = document.createElement("section");
    group.className = "admin-manage-group";
    const heading = document.createElement("h4");
    heading.textContent = title;
    group.append(heading);
    if (description) {
      const copy = document.createElement("p");
      copy.textContent = description;
      group.append(copy);
    }
    return group;
  }

  function createAdminButton(label, className = "admin-button secondary", type = "button") {
    const button = document.createElement("button");
    button.type = type;
    button.className = className;
    button.textContent = label;
    return button;
  }

  function formatDate(value) {
    if (!value) return "—";
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? "—" : new Intl.DateTimeFormat(undefined, {
      dateStyle: "medium",
      timeStyle: "short"
    }).format(date);
  }

  function setButtonBusy(button, busy, label) {
    if (!button.dataset.defaultLabel) button.dataset.defaultLabel = button.textContent;
    button.disabled = busy;
    button.textContent = busy ? label : button.dataset.defaultLabel;
  }

  async function rpc(name, args) {
    const { data, error } = await client.rpc(name, args);
    if (error) throw error;
    return data;
  }
 
  async function authAction(action, payload = {}) {
    const { data, error } = await client.functions.invoke("admin-auth", { body: { action, ...payload } });
    if (error) {
      let serverMessage = data?.error;
      if (!serverMessage && error.context && typeof error.context.clone === "function") {
        try {
          const responseBody = await error.context.clone().json();
          serverMessage = responseBody?.error || responseBody?.message;
        } catch {
          // The response may not contain JSON; retain the SDK error below.
        }
      }
      throw new Error(serverMessage || error.message || "The authentication service request failed.");
    }
    if (data?.error) throw new Error(data.error);
    return data;
  }

  async function submitEdgeForm(form, action, payload, label) {
    const button = form.querySelector('[type="submit"]');
    setButtonBusy(button, true, "Saving…");
    clearMessage();
    try { await authAction(action, payload); showMessage(label, "success"); return true; }
    catch (error) { showRpcError(label, error); return false; }
    finally { setButtonBusy(button, false); }
  }

  function showRpcError(context, error) {
    console.error(`${context}:`, error);
    showMessage(`${context}: ${error?.message || "The database request failed."}`, "error");
  }

  function openSection(name) {
    const panel = document.querySelector(`[data-panel="${name}"]`);
    if (!panel) return;
    document.querySelectorAll("[data-panel]").forEach(section => {
      const active = section === panel;
      section.hidden = !active;
      section.classList.toggle("is-active", active);
    });
    document.querySelectorAll("[data-section]").forEach(button => {
      button.classList.toggle("is-active", button.dataset.section === name);
    });
    pageTitle.textContent = ({ overview: "Overview", users: "Users", tracks: "Tracks", access: "Access management", activity: "Admin activity" })[name];
    if (name === "users") void Promise.all([loadUsers(), loadTracks(), loadRegistrationRequests()]);
    if (name === "tracks") void Promise.all([loadTracks(), loadUsers()]);
    if (name === "activity") void loadActivity();
    if (name === "access") void Promise.all([loadUsers(), loadTracks()]);
  }

  function renderMetricCards(data) {
    const values = [
      data.total_users, data.active_users,
      Number(data.suspended_users || 0) + Number(data.deactivated_users || 0),
      data.total_tracks, data.total_enrollments, data.completed_tracks
    ];
    document.querySelectorAll("[data-overview-metrics] .admin-metric strong").forEach((node, index) => {
      const value = Number(values[index]);
      node.textContent = Number.isFinite(value) ? new Intl.NumberFormat().format(value) : "—";
    });
  }

  function renderRecentUsers(items) {
    const target = document.querySelector("[data-recent-users]");
    target.replaceChildren();
    if (!items.length) {
      target.textContent = "No registrations to show.";
      target.className = "admin-list admin-empty";
      return;
    }
    target.className = "admin-list";
    items.forEach(item => {
      const row = document.createElement("div");
      row.className = "admin-list-row";
      const info = document.createElement("div");
      const name = document.createElement("strong");
      name.textContent = item.display_name || item.username || "New account";
      const email = document.createElement("small");
      email.textContent = item.username ? `@${item.username}` : item.user_id;
      info.append(name, email);
      const date = document.createElement("time");
      date.textContent = formatDate(item.created_at);
      row.append(info, date);
      target.append(row);
    });
  }

  function renderRecentActivity(items) {
    const target = document.querySelector("[data-recent-activity]");
    target.replaceChildren();
    if (!items.length) {
      target.textContent = "No administrative actions recorded.";
      target.className = "admin-list admin-empty";
      return;
    }
    target.className = "admin-list";
    items.forEach(item => {
      const row = document.createElement("div");
      row.className = "admin-list-row";
      const info = document.createElement("div");
      const action = document.createElement("strong");
      action.textContent = String(item.action || "Administrative action").replaceAll("_", " ");
      const targetId = document.createElement("small");
      targetId.textContent = item.target_user_id || item.target_track_id || item.target_id || "System";
      info.append(action, targetId);
      const date = document.createElement("time");
      date.textContent = formatDate(item.created_at);
      row.append(info, date);
      target.append(row);
    });
  }

  async function loadOverview() {
    const data = await rpc("admin_get_overview");
    renderMetricCards(data);
    renderRecentUsers(Array.isArray(data.recent_registrations) ? data.recent_registrations : []);
    renderRecentActivity(Array.isArray(data.recent_activity) ? data.recent_activity : []);
    try { return await refreshRegistrationSummary(); }
    catch (error) { console.warn("Registration request count is unavailable.", error); return null; }
  }

  function showPendingRegistrationDialog(summary) {
    const count = Number(summary?.pending_count || 0);
    const dialog = document.querySelector("[data-registration-dialog]");
    if (!dialog || count < 1 || typeof dialog.showModal !== "function") return;
    const copy = dialog.querySelector("[data-registration-dialog-copy]");
    if (copy) copy.textContent = count === 1
      ? "There is 1 new applicant waiting for your review."
      : count + " applicants are waiting for your review.";
    dialog.showModal();
  }

  async function refreshRegistrationSummary() {
    const summary = await rpc("admin_get_registration_request_summary");
    const badge = document.querySelector("[data-registration-pending-count]");
    if (badge) {
      const count = Number(summary?.pending_count || 0);
      badge.textContent = count > 99 ? "99+" : String(count);
      badge.hidden = count < 1;
      badge.setAttribute("aria-label", count + " pending registration requests");
    }
    return summary;
  }

  function renderRegistrationRequests(items) {
    const list = document.querySelector("[data-registration-requests]");
    list.replaceChildren();
    if (!items.length) {
      setDirectoryMessage(list, "No registration requests match this filter.");
      return;
    }

    items.forEach(item => {
      const card = document.createElement("article");
      card.className = "admin-record-card admin-registration-card";

      const header = document.createElement("div");
      header.className = "admin-record-header";
      const identity = document.createElement("div");
      identity.className = "admin-record-identity-text";
      const name = document.createElement("strong");
      name.textContent = item.display_name || "Unnamed applicant";
      const email = document.createElement("small");
      email.textContent = item.email || "Email unavailable";
      identity.append(name, email);

      const badges = document.createElement("div");
      badges.className = "admin-record-badges";
      const reviewBadge = document.createElement("span");
      reviewBadge.className = "admin-status-badge " + (
        item.review_status === "approved" ? "is-active"
          : item.review_status === "rejected" ? "is-danger" : "is-pending"
      );
      reviewBadge.textContent = String(item.review_status || "pending_review").replaceAll("_", " ");
      badges.append(reviewBadge);
      if (item.review_status === "approved") {
        const inviteBadge = document.createElement("span");
        inviteBadge.className = "admin-status-badge " + (
          item.invitation_status === "sent" ? "is-active"
            : item.invitation_status === "failed" ? "is-danger" : "is-pending"
        );
        inviteBadge.textContent = "Invitation: " + String(item.invitation_status || "not sent").replaceAll("_", " ");
        badges.append(inviteBadge);
      }
      header.append(identity, badges);

      const meta = document.createElement("div");
      meta.className = "admin-registration-meta";
      const username = document.createElement("span");
      username.textContent = "@" + (item.username || "unknown");
      const submitted = document.createElement("span");
      submitted.textContent = "Submitted " + formatDate(item.created_at);
      meta.append(username, submitted);

      card.append(header, meta);
      if (item.request_note) {
        const note = document.createElement("p");
        note.className = "admin-registration-note";
        note.textContent = item.request_note;
        card.append(note);
      }
      if (item.reviewer_notes) {
        const note = document.createElement("p");
        note.className = "admin-registration-review-note";
        note.textContent = "Review note: " + item.reviewer_notes;
        card.append(note);
      }
      if (item.invitation_error) {
        const error = document.createElement("p");
        error.className = "admin-registration-error";
        error.textContent = "Invitation issue: " + item.invitation_error;
        card.append(error);
      }
      if (item.review_status === "approved" && item.invitation_status === "sent") {
        const sent = document.createElement("small");
        sent.className = "admin-registration-sent";
        sent.textContent = "Invitation sent " + formatDate(item.invitation_sent_at);
        card.append(sent);
      }

      const actions = document.createElement("div");
      actions.className = "admin-registration-actions";
      if (item.review_status === "pending_review") {
        const approve = createAdminButton("Approve and send invite", "admin-button primary");
        approve.dataset.approveRegistration = item.id;
        const reject = createAdminButton("Reject", "admin-button admin-danger");
        reject.dataset.rejectRegistration = item.id;
        actions.append(approve, reject);
      } else if (
        item.review_status === "approved"
        && ["pending", "failed", "sending"].includes(item.invitation_status)
      ) {
        const retry = createAdminButton(
          item.invitation_status === "sending" ? "Invitation processing…" : "Send / retry invitation",
          "admin-button secondary"
        );
        retry.dataset.retryRegistrationInvite = item.id;
        retry.disabled = item.invitation_status === "sending";
        actions.append(retry);
      }
      if (actions.childElementCount) card.append(actions);
      list.append(card);
    });
  }

  async function loadRegistrationRequests() {
    const list = document.querySelector("[data-registration-requests]");
    setDirectoryMessage(list, "Loading registration requests…");
    try {
      const result = await rpc("admin_list_registration_requests", {
        p_status: filters.requests.status || "pending_review",
        p_search: filters.requests.search || null,
        p_limit: pageSize,
        p_offset: pages.requests * pageSize
      });
      registrationRequests = Array.isArray(result?.items) ? result.items : [];
      const total = Number(result?.total || 0);
      renderRegistrationRequests(registrationRequests);
      const count = document.querySelector("[data-registration-requests-count]");
      if (count) count.textContent = total.toLocaleString() + " request" + (total === 1 ? "" : "s");
      const page = document.querySelector("[data-registration-page]");
      if (page) page.textContent = "Page " + (pages.requests + 1) + " of " + Math.max(1, Math.ceil(total / pageSize));
      const prev = document.querySelector("[data-registration-prev]");
      const next = document.querySelector("[data-registration-next]");
      if (prev) prev.disabled = pages.requests === 0;
      if (next) next.disabled = (pages.requests + 1) * pageSize >= total;
      await refreshRegistrationSummary();
    } catch (error) {
      showRpcError("Could not load registration requests", error);
      setDirectoryMessage(list, "Registration requests could not be loaded. Check the status message above.");
    }
  }

  function userLabel(user) {
    const name = user.display_name || user.username || user.email || user.user_id;
    return `${name}${user.email && name !== user.email ? ` · ${user.email}` : ""}`;
  }

  function fillAccessSelects() {
    const accountUsers = allActiveUsers.length ? allActiveUsers : users;
    document.querySelectorAll('[data-account-access-form] select[name="user_id"], [data-track-access-form] select[name="user_id"], [data-assign-track-form] select[name="user_id"], [data-admin-import-track-form] select[name="user_id"]').forEach(select => {
      const selected = select.value;
      select.replaceChildren(new Option("Choose a user", ""));
      accountUsers.forEach(user => select.add(new Option(userLabel(user), user.user_id)));
      if (accountUsers.some(user => user.user_id === selected)) select.value = selected;
    });

    const availableTracks = tracks.filter(track => !track.archived_at);
    document.querySelectorAll('[data-assign-track-form] select[name="track_id"], [data-create-user-form] select[name="track_id"]').forEach(select => {
      const selected = select.value;
      const optional = Boolean(select.closest("[data-create-user-form]"));
      select.replaceChildren(new Option(optional ? "Do not assign now" : "Choose a track", ""));
      availableTracks.forEach(track => select.add(new Option(track.name || track.id, track.id)));
      if (availableTracks.some(track => track.id === selected)) select.value = selected;
    });

    // Track-access restrictions may need to be lifted from archived tracks,
    // so keep those visible only in the dedicated access-management selector.
    document.querySelectorAll('[data-track-access-form] select[name="track_id"]').forEach(select => {
      const selected = select.value;
      select.replaceChildren(new Option("Choose a track", ""));
      tracks.forEach(track => select.add(new Option(
        `${track.name || track.id}${track.archived_at ? " (archived)" : ""}`,
        track.id
      )));
      if (tracks.some(track => track.id === selected)) select.value = selected;
    });
  }

  function updateBulkSelectionUI() {
    const countNode = document.querySelector("[data-selected-user-count]");
    const deleteButton = document.querySelector("[data-bulk-delete-users]");
    const selectVisible = document.querySelector("[data-select-visible-users]");
    const visibleUsers = users.filter(user => user.user_id !== currentUserId);
    const selectedVisible = visibleUsers.filter(user => selectedUsers.has(user.user_id)).length;

    const tooManySelected = selectedUsers.size > 50;
    if (countNode) {
      countNode.textContent = tooManySelected
        ? `${selectedUsers.size} selected — maximum 50 per batch`
        : `${selectedUsers.size} selected`;
    }
    if (deleteButton) {
      deleteButton.disabled = selectedUsers.size === 0 || tooManySelected;
      deleteButton.textContent = tooManySelected
        ? "Select 50 accounts or fewer"
        : selectedUsers.size
          ? `Delete selected accounts (${selectedUsers.size})`
          : "Delete selected accounts";
    }
    if (selectVisible) {
      selectVisible.checked = visibleUsers.length > 0 && selectedVisible === visibleUsers.length;
      selectVisible.indeterminate = selectedVisible > 0 && selectedVisible < visibleUsers.length;
    }
  }

  function renderUsers(items) {
    const list = document.querySelector("[data-users-table]");
    list.replaceChildren();
    if (!items.length) {
      setDirectoryMessage(list, "No accounts match these filters.");
      updateBulkSelectionUI();
      return;
    }

    items.forEach(user => {
      const profileMissing = Boolean(user.profile_missing || user.account_status === "needs_setup");
      const card = document.createElement("article");
      card.className = "admin-record-card";

      const header = document.createElement("div");
      header.className = "admin-record-header";
      const identity = document.createElement("div");
      identity.className = "admin-record-identity";
      identity.classList.add("admin-record-identity-with-select");
      const selectorLabel = document.createElement("label");
      selectorLabel.className = "admin-record-select";
      selectorLabel.title = user.user_id === currentUserId
        ? "Your current Super Admin account cannot be deleted."
        : "Select this account for bulk deletion.";
      const selector = document.createElement("input");
      selector.type = "checkbox";
      selector.dataset.selectUser = user.user_id;
      selector.checked = selectedUsers.has(user.user_id);
      selector.disabled = user.user_id === currentUserId;
      selector.setAttribute("aria-label", `Select ${user.email || user.username || "account"} for bulk deletion`);
      const selectorText = document.createElement("span");
      selectorText.textContent = "Select";
      selectorLabel.append(selector, selectorText);
      const identityText = document.createElement("div");
      identityText.className = "admin-record-identity-text";
      const name = document.createElement("strong");
      name.textContent = user.display_name || user.username || "Unnamed account";
      const email = document.createElement("small");
      email.textContent = user.email || user.user_id;
      identityText.append(name, email);
      identity.append(selectorLabel, identityText);

      const badges = document.createElement("div");
      badges.className = "admin-record-badges";
      const statusBadge = document.createElement("span");
      statusBadge.className = "admin-status-pill";
      statusBadge.dataset.status = user.account_status || "active";
      statusBadge.textContent = String(user.account_status || "active").replaceAll("_", " ");
      const roleBadge = document.createElement("span");
      roleBadge.className = "admin-role-pill";
      roleBadge.textContent = user.role === "super_admin" ? "Super Admin" : "User";
      badges.append(statusBadge, roleBadge);
      header.append(identity, badges);

      const meta = document.createElement("div");
      meta.className = "admin-record-meta";
      [["Registered", formatDate(user.created_at)], ["Last sign-in", formatDate(user.last_sign_in_at)],
        ["Username", user.username || "Not set"], ["Account ID", user.user_id]].forEach(([label, value]) => {
        const item = document.createElement("span");
        const caption = document.createElement("small");
        caption.textContent = label;
        const content = document.createElement("strong");
        content.textContent = value;
        item.append(caption, content);
        meta.append(item);
      });

      const toggle = createAdminButton("Manage account", "admin-button secondary admin-record-toggle");
      toggle.dataset.toggleUserDetails = user.user_id;
      toggle.setAttribute("aria-expanded", "false");
      header.append(toggle);

      const details = document.createElement("div");
      details.className = "admin-record-details";
      details.hidden = true;
      details.id = `user-details-${user.user_id}`;

      const grid = document.createElement("div");
      grid.className = "admin-manage-grid";

      const profileGroup = createAdminGroup("Profile and access", profileMissing
        ? "This Auth account has no profile row yet. Initialize it before editing profile details or access."
        : "Edit the learner profile or change the account's access status.");
      if (profileMissing) {
        const warning = document.createElement("div");
        warning.className = "admin-inline-warning";
        warning.textContent = "Needs setup: this account exists in Supabase Authentication but was not initialized in the app database.";
        const repair = createAdminButton("Initialize account profile", "admin-button primary");
        repair.dataset.repairUserProfile = user.user_id;
        profileGroup.append(warning, repair);
      } else {
        const profileForm = document.createElement("form");
        profileForm.className = "admin-form-grid";
        profileForm.dataset.profileForm = user.user_id;
        profileForm.append(
          createField("Display name", "display_name", user.display_name || "", { required: true, maxLength: 100 }),
          createField("Username", "username", user.username || "", { required: true, maxLength: 30 }),
          createField("Timezone", "timezone", user.timezone || "UTC", { maxLength: 80 })
        );
        profileForm.append(createAdminButton("Save profile", "admin-button secondary", "submit"));
        profileGroup.append(profileForm);

        const accessForm = document.createElement("form");
        accessForm.className = "admin-form-grid admin-inline-access-form";
        accessForm.dataset.rowAccessForm = user.user_id;
        accessForm.append(
          createField("Account action", "action", "suspend", { options: [
            ["Activate", "activate"], ["Deactivate", "deactivate"], ["Suspend", "suspend"], ["Restore", "restore"]
          ] }),
          createField("Reason (optional)", "reason", "", { maxLength: 500, placeholder: "Reason for this change" })
        );
        accessForm.append(createAdminButton("Apply account action", "admin-button secondary", "submit"));
        profileGroup.append(accessForm);
      }

      const emailGroup = createAdminGroup("Login credentials", "Change the sign-in email, set a password, or send a password reset link.");
      const emailForm = document.createElement("form");
      emailForm.className = "admin-form-grid";
      emailForm.dataset.emailForm = user.user_id;
      emailForm.append(createField("Login email", "email", user.email || "", { type: "email", required: true, maxLength: 320, autocomplete: "email" }));
      emailForm.append(createAdminButton("Update email", "admin-button secondary", "submit"));

      const passwordForm = document.createElement("form");
      passwordForm.className = "admin-form-grid";
      passwordForm.dataset.passwordForm = user.user_id;
      passwordForm.append(createField("New password (minimum 8 characters)", "password", "", {
        type: "password", required: true, minLength: 8, autocomplete: "new-password"
      }));
      passwordForm.append(createAdminButton("Set password", "admin-button secondary", "submit"));

      const resetForm = document.createElement("form");
      resetForm.dataset.resetPasswordForm = user.user_id;
      resetForm.append(createAdminButton("Send password reset email", "admin-button secondary", "submit"));
      emailGroup.append(emailForm, passwordForm, resetForm);

      const trackGroup = createAdminGroup("Learning track", "Assign a track directly to this account.");
      const assignForm = document.createElement("form");
      assignForm.className = "admin-form-grid";
      assignForm.dataset.rowAssignTrack = user.user_id;
      const trackOptions = [["Choose a track", ""]].concat(tracks.filter(track => !track.archived_at).map(track => [track.name || "Untitled track", track.id]));
      assignForm.append(createField("Track to assign", "track_id", "", { options: trackOptions, required: true }));
      const assignTrackButton = createAdminButton("Assign track", "admin-button secondary", "submit");
      assignTrackButton.disabled = profileMissing;
      assignForm.append(assignTrackButton);
      if (profileMissing) {
        const note = document.createElement("p");
        note.className = "admin-muted-note";
        note.textContent = "Initialize the account profile before assigning tracks.";
        trackGroup.append(note);
      }
      trackGroup.append(assignForm);

      const roleGroup = createAdminGroup("Administrator privileges", "Super Admin can control all accounts and learning tracks.");
      const rolePanel = document.createElement("div");
      rolePanel.className = "admin-role-panel";
      const roleCopy = document.createElement("p");
      if (profileMissing) {
        roleCopy.textContent = "Initialize the account profile before changing administrator privileges.";
        rolePanel.append(roleCopy);
      } else if (user.role === "super_admin" && user.user_id === currentUserId && activeSuperAdminCount <= 1) {
        roleCopy.textContent = "You are the only active Super Admin. Choose another active user to receive the role before your access is removed.";
        const transferForm = document.createElement("form");
        transferForm.dataset.transferRoleForm = user.user_id;
        transferForm.className = "admin-form-grid";
        const successorOptions = [["Choose an active user", ""]].concat(
          eligibleSuccessors.map(candidate => [userLabel(candidate), candidate.user_id])
        );
        transferForm.append(createField("Successor Super Admin", "target_user", "", {
          options: successorOptions, required: true
        }));
        const transferButton = createAdminButton(
          eligibleSuccessors.length ? "Transfer admin access and remove me" : "No eligible successor available",
          "admin-button primary",
          "submit"
        );
        transferButton.disabled = !eligibleSuccessors.length;
        transferForm.append(transferButton);
        rolePanel.append(roleCopy, transferForm);
      } else {
        roleCopy.textContent = user.role === "super_admin"
          ? "This account has full Super Admin privileges."
          : "Grant this account full Super Admin privileges.";
        const roleButton = createAdminButton(
          user.role === "super_admin" ? "Remove Super Admin role" : "Make Super Admin"
        );
        roleButton.dataset.roleAction = user.role === "super_admin" ? "revoke_super_admin" : "promote_super_admin";
        roleButton.dataset.targetUser = user.user_id;
        if (user.account_status !== "active") roleButton.disabled = true;
        rolePanel.append(roleCopy, roleButton);
      }
      roleGroup.append(rolePanel);

      const securityGroup = createAdminGroup("Account security", "Revoke active sessions if access needs to be reset.");
      const revokeSessions = createAdminButton("Revoke active sessions", "admin-button secondary");
      revokeSessions.dataset.revokeUserSessions = user.user_id;
      securityGroup.append(revokeSessions);

      const dangerGroup = createAdminGroup("Danger zone", "Permanently remove this Auth account and its linked app data.");
      const deleteButton = createAdminButton("Delete user account", "admin-button admin-danger");
      deleteButton.dataset.deleteUser = user.user_id;
      deleteButton.dataset.deleteEmail = user.email || "";
      if (user.user_id === currentUserId) deleteButton.disabled = true;
      dangerGroup.append(deleteButton);

      grid.append(profileGroup, emailGroup, trackGroup, roleGroup, securityGroup, dangerGroup);
      details.append(grid);
      card.append(header, meta, details);
      list.append(card);
    });
    updateBulkSelectionUI();
  }

  async function loadUsers() {
    const body = document.querySelector("[data-users-table]");
    setDirectoryMessage(body, "Loading accounts…");
    try {
      const result = await rpc("admin_list_users", {
        p_search: filters.users.search || null,
        p_status: filters.users.status || null,
        p_role: filters.users.role || null,
        p_limit: pageSize,
        p_offset: pages.users * pageSize
      });
      users = Array.isArray(result?.items) ? result.items : [];
      const [roster, activeUsers] = await Promise.all([
        rpc("admin_list_users", { p_status: "active", p_role: "super_admin", p_limit: 100, p_offset: 0 }),
        rpc("admin_list_users", { p_status: "active", p_limit: 100, p_offset: 0 })
      ]);
      activeSuperAdminCount = Number(roster?.total || 0);
      allActiveUsers = Array.isArray(activeUsers?.items) ? activeUsers.items : [];
      eligibleSuccessors = allActiveUsers.filter(item => item.role !== "super_admin" && item.user_id !== currentUserId);
      const rosterSummary = document.querySelector("[data-role-roster-count]");
      if (rosterSummary) rosterSummary.textContent = `${activeSuperAdminCount} active Super Admin${activeSuperAdminCount === 1 ? "" : "s"}.`;
      totals.users = Number(result?.total || 0);
      renderUsers(users);
      document.querySelector("[data-users-count]").textContent = `${totals.users.toLocaleString()} account${totals.users === 1 ? "" : "s"}`;
      document.querySelector("[data-users-page]").textContent = `Page ${pages.users + 1} of ${Math.max(1, Math.ceil(totals.users / pageSize))}`;
      document.querySelector("[data-users-prev]").disabled = pages.users === 0;
      document.querySelector("[data-users-next]").disabled = (pages.users + 1) * pageSize >= totals.users;
      fillAccessSelects();
    } catch (error) {
      showRpcError("Could not load users", error);
      setDirectoryMessage(body, "User data could not be loaded. Check the status message above.");
    }
  }

  function renderTracks(items) {
    const list = document.querySelector("[data-tracks-table]");
    list.replaceChildren();
    if (!items.length) {
      setDirectoryMessage(list, "No tracks match this search.");
      return;
    }

    items.forEach(track => {
      const card = document.createElement("article");
      card.className = "admin-record-card admin-track-card";

      const header = document.createElement("div");
      header.className = "admin-record-header";
      const identity = document.createElement("div");
      identity.className = "admin-record-identity";
      const name = document.createElement("strong");
      name.textContent = track.name || "Untitled track";
      const subtitle = document.createElement("small");
      subtitle.textContent = track.subtitle || track.description || "No description";
      identity.append(name, subtitle);

      const badges = document.createElement("div");
      badges.className = "admin-record-badges";
      const visibility = document.createElement("span");
      visibility.className = "admin-role-pill";
      visibility.textContent = track.visibility === "public" ? "Public · Guest visible" : "Private · Assigned only";
      const state = document.createElement("span");
      state.className = "admin-status-pill";
      state.dataset.status = track.archived_at ? "deactivated" : "active";
      state.textContent = track.archived_at ? "Archived" : "Active";
      badges.append(visibility, state);
      header.append(identity, badges);

      const meta = document.createElement("div");
      meta.className = "admin-record-meta";
      [["Owner", track.owner_display_name || track.owner_id || "—"], ["Modules", track.module_count ?? 0],
        ["Enrollments", track.enrollment_count ?? 0], ["Track ID", track.id]].forEach(([label, value]) => {
        const item = document.createElement("span");
        const caption = document.createElement("small");
        caption.textContent = label;
        const content = document.createElement("strong");
        content.textContent = String(value);
        item.append(caption, content);
        meta.append(item);
      });

      const toggle = createAdminButton("Manage track", "admin-button secondary admin-record-toggle");
      toggle.dataset.toggleTrackDetails = track.id;
      toggle.setAttribute("aria-expanded", "false");
      header.append(toggle);

      const details = document.createElement("div");
      details.className = "admin-record-details";
      details.hidden = true;
      details.id = `track-details-${track.id}`;

      const grid = document.createElement("div");
      grid.className = "admin-manage-grid";

      const editGroup = createAdminGroup("Track details", "Update the canonical track details. Access is controlled separately through user assignment.");
      const editForm = document.createElement("form");
      editForm.className = "admin-form-grid";
      editForm.dataset.trackEditForm = track.id;
      const descriptionField = createField("Description", "description", track.description || "", {
        multiline: true, rows: 4, maxLength: 4000
      });
      descriptionField.classList.add("admin-field-wide");
      editForm.append(
        createField("Track name", "name", track.name || "", { required: true, maxLength: 160 }),
        createField("Subtitle", "subtitle", track.subtitle || "", { maxLength: 240 }),
        descriptionField,

      );
      editForm.append(createAdminButton("Save track details", "admin-button primary", "submit"));
      editGroup.append(editForm);

      const visibilityGroup = createAdminGroup(
        "Guest visibility",
        "Only the Super Admin can publish or make a track private. Public tracks appear in the guest catalogue; private tracks require explicit user assignment."
      );
      const visibilityForm = document.createElement("form");
      visibilityForm.className = "admin-form-grid";
      visibilityForm.dataset.trackVisibilityForm = track.id;
      visibilityForm.append(
        createField("Visibility", "visibility", track.visibility || "private", {
          options: [
            ["Private · Assigned users only", "private"],
            ["Public · Guest access", "public"]
          ]
        }),
        createAdminButton("Save visibility", "admin-button primary", "submit")
      );
      visibilityGroup.append(visibilityForm);

      const contentGroup = createAdminGroup("Track content", "Load the complete content JSON before editing. Omitted items may be removed when saved.");
      const contentForm = document.createElement("form");
      contentForm.className = "admin-content-editor";
      contentForm.dataset.trackContentForm = track.id;
      const area = createField("Learning Quest content JSON", "content_json", "", {
        multiline: true, rows: 14, spellcheck: false,
        placeholder: "Select Load content JSON to fetch this track's full structure."
      });
      area.querySelector("textarea").classList.add("admin-json-editor");
      const contentActions = document.createElement("div");
      contentActions.className = "admin-form-actions";
      const load = createAdminButton("Load content JSON", "admin-button secondary");
      load.dataset.loadTrackContent = track.id;
      const saveContent = createAdminButton("Save full content", "admin-button primary", "submit");
      contentActions.append(load, saveContent);
      contentForm.append(area, contentActions);
      contentGroup.append(contentForm);

      const controls = document.createElement("div");
      controls.className = "admin-track-controls";
      const archive = createAdminButton(track.archived_at ? "Restore track" : "Archive track", "admin-button secondary");
      archive.dataset.archiveTrack = track.id;
      archive.dataset.archive = track.archived_at ? "false" : "true";
      const remove = createAdminButton("Permanently delete track", "admin-button admin-danger");
      remove.dataset.deleteTrack = track.id;
      remove.dataset.trackName = track.name || "";
      controls.append(archive, remove);

      grid.append(editGroup, visibilityGroup, contentGroup);
      details.append(grid, controls);
      card.append(header, meta, details);
      list.append(card);
    });
  }

  async function loadTracks() {
    const body = document.querySelector("[data-tracks-table]");
    setDirectoryMessage(body, "Loading tracks…");
    try {
      const result = await rpc("admin_list_tracks", {
        p_search: filters.tracks.search || null,
        p_limit: pageSize,
        p_offset: pages.tracks * pageSize
      });
      tracks = Array.isArray(result?.items) ? result.items : [];
      totals.tracks = Number(result?.total || 0);
      renderTracks(tracks);
      document.querySelector("[data-tracks-count]").textContent = `${totals.tracks.toLocaleString()} track${totals.tracks === 1 ? "" : "s"}`;
      document.querySelector("[data-tracks-page]").textContent = `Page ${pages.tracks + 1} of ${Math.max(1, Math.ceil(totals.tracks / pageSize))}`;
      document.querySelector("[data-tracks-prev]").disabled = pages.tracks === 0;
      document.querySelector("[data-tracks-next]").disabled = (pages.tracks + 1) * pageSize >= totals.tracks;
      fillAccessSelects();
    } catch (error) {
      showRpcError("Could not load tracks", error);
      setDirectoryMessage(body, "Track data could not be loaded. Check the status message above.");
    }
  }

  function renderActivity(items) {
    const body = document.querySelector("[data-activity-table]");
    body.replaceChildren();
    if (!items.length) {
      setEmptyRow(body, 4, "No audit entries to show.");
      return;
    }
    items.forEach(item => {
      const row = document.createElement("tr");
      createCell(row, String(item.action || "Administrative action").replaceAll("_", " "));
      createCell(row, item.actor_id);
      createCell(row, item.target_user_id || item.target_track_id || item.target_id);
      createCell(row, formatDate(item.created_at));
      body.append(row);
    });
  }

  async function loadActivity() {
    const body = document.querySelector("[data-activity-table]");
    body.replaceChildren();
    setEmptyRow(body, 4, "Loading audit log…");
    try {
      const result = await rpc("admin_get_audit_logs", {
        p_search: filters.activity.search || null,
        p_limit: pageSize,
        p_offset: pages.activity * pageSize
      });
      const items = Array.isArray(result) ? result : [];
      totals.activity = items.length;
      renderActivity(items);
      document.querySelector("[data-activity-page]").textContent = `Page ${pages.activity + 1}`;
      document.querySelector("[data-activity-prev]").disabled = pages.activity === 0;
      document.querySelector("[data-activity-next]").disabled = items.length < pageSize;
    } catch (error) {
      showRpcError("Could not load admin activity", error);
      setEmptyRow(body, 4, "Audit data could not be loaded.");
    }
  }

  async function submitForm(form, rpcName, args, label) {
    const button = form.querySelector('[type="submit"]');
    setButtonBusy(button, true, "Saving…");
    clearMessage();
    try {
      await rpc(rpcName, args);
      showMessage(label, "success");
      return true;
    } catch (error) {
      showRpcError(label, error);
      return false;
    } finally {
      setButtonBusy(button, false);
    }
  }

  document.querySelectorAll("[data-section]").forEach(button => {
    button.addEventListener("click", () => openSection(button.dataset.section));
  });
  document.querySelectorAll("[data-open-section]").forEach(button => {
    button.addEventListener("click", () => openSection(button.dataset.openSection));
  });
  document.querySelector("[data-refresh]").addEventListener("click", async event => {
    setButtonBusy(event.currentTarget, true, "Refreshing…");
    clearMessage();
    try {
      await loadOverview();
      showMessage("Overview refreshed.", "success");
    } catch (error) {
      showRpcError("Could not refresh overview", error);
    } finally {
      setButtonBusy(event.currentTarget, false);
    }
  });

  document.querySelector("[data-user-filters]").addEventListener("submit", event => {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    selectedUsers.clear();
    filters.users = { search: String(values.get("search") || "").trim(), status: String(values.get("status") || ""), role: String(values.get("role") || "") };
    pages.users = 0;
    void loadUsers();
  });
  document.querySelector("[data-track-filters]").addEventListener("submit", event => {
    event.preventDefault();
    filters.tracks.search = String(new FormData(event.currentTarget).get("search") || "").trim();
    pages.tracks = 0;
    void loadTracks();
  });
  document.querySelector("[data-activity-filters]").addEventListener("submit", event => {
    event.preventDefault();
    filters.activity.search = String(new FormData(event.currentTarget).get("search") || "").trim();
    pages.activity = 0;
    void loadActivity();
  });
  document.querySelector("[data-registration-filters]").addEventListener("submit", event => {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    filters.requests = {
      search: String(values.get("search") || "").trim(),
      status: String(values.get("status") || "pending_review")
    };
    pages.requests = 0;
    void loadRegistrationRequests();
  });
  document.querySelector("[data-refresh-registration-requests]").addEventListener("click", async event => {
    setButtonBusy(event.currentTarget, true, "Refreshing…");
    try {
      await loadRegistrationRequests();
      showMessage("Registration request queue refreshed.", "success");
    } finally {
      setButtonBusy(event.currentTarget, false);
    }
  });
  document.querySelector("[data-registration-prev]").addEventListener("click", () => {
    pages.requests = Math.max(0, pages.requests - 1);
    void loadRegistrationRequests();
  });
  document.querySelector("[data-registration-next]").addEventListener("click", () => {
    pages.requests += 1;
    void loadRegistrationRequests();
  });
  document.querySelector("[data-registration-requests]").addEventListener("click", async event => {
    const approve = event.target.closest("[data-approve-registration]");
    const reject = event.target.closest("[data-reject-registration]");
    const retry = event.target.closest("[data-retry-registration-invite]");
    if (!approve && !reject && !retry) return;

    const button = approve || reject || retry;
    const requestId = approve?.dataset.approveRegistration
      || reject?.dataset.rejectRegistration
      || retry?.dataset.retryRegistrationInvite;
    if (!requestId) return;

    if (reject && !window.confirm("Reject this registration request? No Auth account will be created.")) return;
    if (approve && !window.confirm("Approve this applicant and send a secure account invitation?")) return;

    setButtonBusy(button, true, approve ? "Approving…" : reject ? "Rejecting…" : "Sending…");
    clearMessage();
    try {
      if (approve || reject) {
        const notes = reject ? (window.prompt("Optional internal review note:") || "").trim() : null;
        await rpc("admin_review_registration_request", {
          p_request_id: requestId,
          p_decision: approve ? "approve" : "reject",
          p_reviewer_notes: notes
        });
      }

      if (approve || retry) {
        const result = await authAction("send_registration_invitation", { request_id: requestId });
        if (result?.invitation_status === "sent") {
          showMessage("Applicant approved and invitation email sent.", "success");
        } else if (result?.already_sent) {
          showMessage("This invitation was already sent.", "success");
        } else if (result?.in_progress) {
          showMessage("Invitation processing is already in progress.", "info");
        } else {
          showMessage("Request approved. Invitation status: " + (result?.invitation_status || "pending") + ".", "info");
        }
      } else {
        showMessage("Registration request rejected.", "success");
      }
    } catch (error) {
      showRpcError("Could not process registration request", error);
    } finally {
      await Promise.all([loadRegistrationRequests(), refreshRegistrationSummary().catch(() => null)]);
      setButtonBusy(button, false);
    }
  });


  document.querySelector("[data-users-prev]").addEventListener("click", () => { pages.users = Math.max(0, pages.users - 1); void loadUsers(); });
  document.querySelector("[data-users-next]").addEventListener("click", () => { pages.users += 1; void loadUsers(); });
  document.querySelector("[data-tracks-prev]").addEventListener("click", () => { pages.tracks = Math.max(0, pages.tracks - 1); void loadTracks(); });
  document.querySelector("[data-tracks-next]").addEventListener("click", () => { pages.tracks += 1; void loadTracks(); });
  document.querySelector("[data-activity-prev]").addEventListener("click", () => { pages.activity = Math.max(0, pages.activity - 1); void loadActivity(); });
  document.querySelector("[data-activity-next]").addEventListener("click", () => { pages.activity += 1; void loadActivity(); });

  document.querySelector("[data-users-table]").addEventListener("submit", async event => {
    event.preventDefault();
    const profileForm = event.target.closest("[data-profile-form]");
    const accessForm = event.target.closest("[data-row-access-form]");
    const assignForm = event.target.closest("[data-row-assign-track]");
    if (assignForm) {
      const values = new FormData(assignForm);
      const saved = await submitForm(assignForm, "admin_link_user_track", {
        p_user: assignForm.dataset.rowAssignTrack,
        p_track: String(values.get("track_id") || "")
      }, "Track assigned to account.");
      if (saved) await Promise.all([loadUsers(), loadOverview()]);
    } else if (profileForm) {
      const values = new FormData(profileForm);
      const saved = await submitForm(profileForm, "admin_update_profile", {
        p_user: profileForm.dataset.profileForm,
        p_changes: {
          display_name: String(values.get("display_name") || ""),
          username: String(values.get("username") || ""),
          timezone: String(values.get("timezone") || "")
        }
      }, "Profile updated.");
      if (saved) await loadUsers();
    } else if (accessForm) {
      const values = new FormData(accessForm);
      const saved = await submitForm(accessForm, "admin_set_account_access", {
        p_user: accessForm.dataset.rowAccessForm,
        p_action: String(values.get("action") || ""),
        p_reason: String(values.get("reason") || "") || null,
        p_expires_at: null
      }, "Account access updated.");
      if (saved) await loadUsers();
    }
  });

  document.querySelector("[data-account-access-form]").addEventListener("submit", async event => {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    const expires = String(values.get("expires_at") || "");
    const saved = await submitForm(event.currentTarget, "admin_set_account_access", {
      p_user: String(values.get("user_id") || ""),
      p_action: String(values.get("action") || ""),
      p_reason: String(values.get("reason") || "") || null,
      p_expires_at: expires ? new Date(expires).toISOString() : null
    }, "Account access updated.");
    if (saved) {
      event.currentTarget.reset();
      await loadUsers();
    }
  });

  document.querySelector("[data-track-access-form]").addEventListener("submit", async event => {
    event.preventDefault();
    const values = new FormData(event.currentTarget);
    const expires = String(values.get("expires_at") || "");
    const saved = await submitForm(event.currentTarget, "admin_set_track_access", {
      p_user: String(values.get("user_id") || ""),
      p_track: String(values.get("track_id") || ""),
      p_action: String(values.get("action") || ""),
      p_reason: String(values.get("reason") || "") || null,
      p_expires_at: expires ? new Date(expires).toISOString() : null
    }, "Track access updated.");
    if (saved) event.currentTarget.reset();
  });

  document.querySelector("[data-create-user-form]").addEventListener("submit", async event => {
    event.preventDefault(); const form = event.currentTarget, values = new FormData(form), button = form.querySelector('[type="submit"]');
    setButtonBusy(button, true, "Creating…");
    try {
      await authAction("create_user", { display_name: String(values.get("display_name") || "").trim(), username: String(values.get("username") || "").trim(),
        email: String(values.get("email") || "").trim().toLowerCase(), password: String(values.get("password") || ""), track_id: String(values.get("track_id") || "") || undefined });
      form.reset(); document.querySelector("[data-create-user-panel]").open = false; showMessage("User account created.", "success"); await loadUsers();
    } catch (error) {
      const message = String(error?.message || "");
      if (/already (?:been )?registered|already exists|duplicate key/i.test(message)) {
        showMessage("This email is already registered in Supabase Authentication. Search the Users directory; accounts missing an app profile appear under Status: Needs setup.", "error");
      } else {
        showRpcError("Could not create user", error);
      }
    }
    finally { setButtonBusy(button, false); }
  });
  document.querySelector("[data-focus-create-user]").addEventListener("click", () => {
    const panel = document.querySelector("[data-create-user-panel]"); panel.open = true; panel.scrollIntoView({ behavior: "smooth", block: "center" }); panel.querySelector('input[name="display_name"]').focus();
  });
  document.querySelector("[data-admin-import-track-form]").addEventListener("submit", async event => {
    event.preventDefault();
    const form = event.currentTarget;
    const values = new FormData(form);
    const file = values.get("track_file");
    const button = form.querySelector('[type="submit"]');
    if (!(file instanceof File) || !file.size) {
      showMessage("Choose a non-empty Follow Track file first.", "error");
      return;
    }
    if (file.size > 5 * 1024 * 1024) {
      showMessage("The track file is larger than 5 MB.", "error");
      return;
    }
    setButtonBusy(button, true, "Validating file…");
    clearMessage();
    let trackId = null;
    try {
      const pack = JSON.parse(await file.text());
      const errors = [];
      if (!pack || pack.format !== "learning-quest-content") errors.push("Unsupported file format.");
      if (Number(pack?.schemaVersion) !== 1) errors.push("The file must use schema version 1.");
      if (!pack?.track || typeof pack.track.name !== "string" || !pack.track.name.trim()) errors.push("A track name is required.");
      if (!Array.isArray(pack?.modules) || !pack.modules.length) errors.push("At least one module is required.");
      if (Array.isArray(pack?.modules)) {
        pack.modules.forEach((module, index) => {
          if (!module || typeof module.title !== "string" || !module.title.trim()) errors.push("Module " + (index + 1) + " needs a title.");
          if (!Array.isArray(module?.topics) || !module.topics.length) errors.push("Module " + (index + 1) + " needs at least one topic.");
        });
      }
      if (errors.length) throw new Error(errors.join(" "));
      const { data, error } = await client.rpc("import_learningquest_v1", { p_pack: pack });
      if (error) throw error;
      if (!data || typeof data !== "string") throw new Error("Supabase did not return a valid track ID.");
      trackId = data;
      const targetUser = String(values.get("user_id") || "");
      if (targetUser) {
        try {
          await rpc("admin_link_user_track", { p_user: targetUser, p_track: trackId });
        } catch (assignmentError) {
          showMessage('Track "' + pack.track.name + '" was imported into the admin library, but assignment failed: ' + (assignmentError.message || "database error") + ". You can assign it from Access management.", "error");
          await Promise.all([loadTracks(), loadOverview()]);
          return;
        }
      }
      form.reset();
      showMessage(targetUser
        ? 'Imported "' + pack.track.name + '" and assigned it. The learner will see a notice at their next login.'
        : 'Imported "' + pack.track.name + '" into the admin library.', "success");
      await Promise.all([loadTracks(), loadOverview()]);
    } catch (error) {
      console.error("Admin track import failed:", error);
      showRpcError(trackId ? "Track imported but follow-up failed" : "Track import failed", error);
    } finally {
      setButtonBusy(button, false);
    }
  });

  document.querySelector("[data-download-track-prompt]").addEventListener("click", () => {
    const prompt = [
      "Create a complete learning track that can be imported directly into Follow Track.",
      "",
      "Return ONLY valid JSON. Do not use Markdown fences or add commentary.",
      "",
      "Required structure:",
      "{",
      '  "format": "learning-quest-content",',
      '  "schemaVersion": 1,',
      '  "track": {"ownerName":"Learner","name":"Concise track name","subtitle":"Short outcome-focused subtitle","description":"One-sentence description"},',
      '  "modules": [{"number":1,"title":"Module title","topics":["Topic",{"title":"Parent topic","subtopics":["Subtopic"]}],"questions":["Useful review question"],"tasks":["Practical task with an observable completion condition"]}],',
      '  "coding": [],',
      '  "machine": [],',
      '  "rewards": []',
      "}",
      "",
      "Rules:",
      "- schemaVersion must be the number 1.",
      "- Include all six top-level keys shown above; do not add custom keys.",
      "- Create a coherent curriculum appropriate to the supplied goal and starting level.",
      "- Every module needs a title, at least one topic, a questions array and at least one practical task.",
      "- Topics may be strings or objects with a title and optional subtopics array of strings.",
      "- coding and machine must always be arrays.",
      "- Include one unique reward for every module, every coding challenge, every machine task, and one final track-completion reward. Use zero-based triggerIndex for module, coding and machine rewards. The final track reward uses triggerType track and no triggerIndex.",
      "- Use specific, non-duplicated content. Include testing, debugging, security and deployment when relevant.",
      "- Escape JSON strings correctly. Ensure the result parses as JSON and can be imported without editing."
    ].join("\n");
    const blob = new Blob([prompt], { type: "text/plain;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "follow-track-ai-track-prompt.txt";
    document.body.append(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    showMessage("AI track prompt downloaded. Paste it into ChatGPT, Copilot or another LLM.", "success");
  });

  document.querySelector("[data-create-track-form]").addEventListener("submit", async event => {
    event.preventDefault(); const form = event.currentTarget, values = new FormData(form);
    const saved = await submitForm(form, "admin_create_track", { p_changes: { name: String(values.get("name") || "").trim(), subtitle: String(values.get("subtitle") || "").trim(),
      description: String(values.get("description") || "").trim(), source: "admin", schema_version: 1 } }, "Track created.");
    if (saved) { form.reset(); await Promise.all([loadTracks(), loadOverview()]); }
  });
  document.querySelector("[data-assign-track-form]").addEventListener("submit", async event => {
    event.preventDefault(); const form = event.currentTarget, values = new FormData(form);
    const saved = await submitForm(form, "admin_link_user_track", { p_user: String(values.get("user_id") || ""), p_track: String(values.get("track_id") || "") }, "Track assigned to user.");
    if (saved) { form.reset(); await Promise.all([loadUsers(), loadOverview()]); }
  });

  document.querySelector("[data-users-table]").addEventListener("change", event => {
    const checkbox = event.target.closest("[data-select-user]");
    if (!checkbox) return;
    const user = users.find(item => item.user_id === checkbox.dataset.selectUser);
    if (!user || user.user_id === currentUserId) {
      checkbox.checked = false;
      return;
    }
    if (checkbox.checked) {
      selectedUsers.set(user.user_id, {
        user_id: user.user_id,
        email: user.email || "",
        username: user.username || null
      });
    } else {
      selectedUsers.delete(user.user_id);
    }
    updateBulkSelectionUI();
  });

  document.querySelector("[data-select-visible-users]").addEventListener("change", event => {
    users.forEach(user => {
      if (user.user_id === currentUserId) return;
      if (event.currentTarget.checked) {
        selectedUsers.set(user.user_id, {
          user_id: user.user_id,
          email: user.email || "",
          username: user.username || null
        });
      } else {
        selectedUsers.delete(user.user_id);
      }
    });
    renderUsers(users);
  });

  document.querySelector("[data-bulk-delete-users]").addEventListener("click", async event => {
    const button = event.currentTarget;
    const targets = Array.from(selectedUsers.values());
    if (!targets.length) return;

    setButtonBusy(button, true, `Deleting ${targets.length} accounts…`);
    clearMessage();
    try {
      const result = await authAction("delete_users_bulk", { targets });
      const deleted = Array.isArray(result?.deleted) ? result.deleted : [];
      const failed = Array.isArray(result?.failed) ? result.failed : [];
      deleted.forEach(item => selectedUsers.delete(item.user_id));
      const removedFileCount = deleted.reduce(
        (sum, item) => sum + Number(item.storage_files_removed || 0), 0
      );
      if (failed.length) {
        const failureText = failed.slice(0, 3)
          .map(item => `${item.email}: ${item.error}`)
          .join(" | ");
        showMessage(
          `Deleted ${deleted.length} of ${targets.length} selected accounts. ${failed.length} failed. ${failureText}`,
          deleted.length ? "info" : "error"
        );
      } else {
        showMessage(
          `Deleted all ${deleted.length} selected accounts and removed ${removedFileCount} avatar file(s).`,
          "success"
        );
      }
      await Promise.all([loadUsers(), loadOverview(), loadActivity()]);
    } catch (error) {
      showRpcError("Bulk account deletion failed", error);
      await loadUsers();
    } finally {
      setButtonBusy(button, false);
      updateBulkSelectionUI();
    }
  });

  document.querySelector("[data-users-table]").addEventListener("click", async event => {
    const toggle = event.target.closest("[data-toggle-user-details]");
    if (toggle) {
      const panel = toggle.closest(".admin-record-card")?.querySelector(".admin-record-details");
      if (panel) {
        panel.hidden = !panel.hidden;
        toggle.setAttribute("aria-expanded", String(!panel.hidden));
        toggle.textContent = panel.hidden ? "Manage account" : "Close management";
      }
      return;
    }
    const repair = event.target.closest("[data-repair-user-profile]");
    if (repair) {
      if (!window.confirm("Initialize this account's missing app profile and default learning records?")) return;
      setButtonBusy(repair, true, "Initializing…");
      try {
        const result = await authAction("repair_user_profile", { target_user: repair.dataset.repairUserProfile });
        showMessage(result?.already_initialized ? "This account profile is already initialized." : "Account profile initialized. The account can now be managed normally.", "success");
        await Promise.all([loadUsers(), loadOverview()]);
      } catch (error) {
        showRpcError("Could not initialize account profile", error);
      } finally {
        setButtonBusy(repair, false);
      }
      return;
    }
    const revoke = event.target.closest("[data-revoke-user-sessions]");
    if (revoke) {
      if (!window.confirm("Revoke all active sessions for this account? The user will need to sign in again.")) return;
      setButtonBusy(revoke, true, "Revoking…");
      try {
        await authAction("revoke_sessions", { target_user: revoke.dataset.revokeUserSessions });
        showMessage("Active sessions revoked.", "success");
        await loadActivity();
      } catch (error) {
        showRpcError("Could not revoke sessions", error);
      } finally {
        setButtonBusy(revoke, false);
      }
      return;
    }
    const role = event.target.closest("[data-role-action]");
    if (role) {
      const id = role.dataset.targetUser, action = role.dataset.roleAction, user = users.find(item => item.user_id === id), name = user?.display_name || user?.email || "this account";
      if (!window.confirm(action === "promote_super_admin" ? `Grant full Super Admin access to ${name}?` : `Remove Super Admin access from ${name}?`)) return;
      setButtonBusy(role, true, "Updating…");
      try { await authAction(action, { target_user: id }); showMessage("Administrator role updated.", "success");
        if (id === currentUserId) { await window.FollowTrackAuth.signOut(); window.location.replace("../app/dashboard.html"); return; }
        await Promise.all([loadUsers(), loadActivity()]);
      } catch (error) { showRpcError("Could not update administrator role", error); }
      finally { setButtonBusy(role, false); }
      return;
    }
    const remove = event.target.closest("[data-delete-user]");
    if (remove) {
      if (!window.confirm("Delete this user account permanently?")) return;
      const typedEmail = window.prompt("Type the account email to confirm deletion:");
      if ((typedEmail || "").trim().toLowerCase() !== (remove.dataset.deleteEmail || "").trim().toLowerCase()) {
        showMessage("Deletion cancelled because the email confirmation did not match.", "info");
        return;
      }
      setButtonBusy(remove, true, "Deleting…");
      try { await authAction("delete_user", { target_user: remove.dataset.deleteUser }); showMessage("User account deleted.", "success"); await Promise.all([loadUsers(), loadOverview()]); }
      catch (error) { showRpcError("Could not delete user", error); }
      finally { setButtonBusy(remove, false); }
    }
  });
  document.querySelector("[data-users-table]").addEventListener("submit", async event => {
    const transfer = event.target.closest("[data-transfer-role-form]");
    if (transfer) {
      event.preventDefault(); const id = String(new FormData(transfer).get("target_user") || ""), candidate = eligibleSuccessors.find(item => item.user_id === id);
      if (!candidate) { showMessage("Select an active user who is not already a Super Admin.", "error"); return; }
      const name = userLabel(candidate);
      if (!window.confirm(`Transfer Super Admin control to ${name}? Your own role will be removed in the same transaction.`)) return;
      if (window.prompt('Type "TRANSFER" to confirm the handover:') !== "TRANSFER") { showMessage("Handover cancelled. Your access is unchanged.", "info"); return; }
      const button = transfer.querySelector('[type="submit"]'); setButtonBusy(button, true, "Transferring…");
      try { await authAction("transfer_super_admin", { target_user: id }); await window.FollowTrackAuth.signOut(); window.location.replace("../app/dashboard.html"); }
      catch (error) { showRpcError("Super Admin handover failed", error); setButtonBusy(button, false); }
      return;
    }
    const email = event.target.closest("[data-email-form]"), password = event.target.closest("[data-password-form]"), reset = event.target.closest("[data-reset-password-form]");
    if (email) {
      event.preventDefault(); const value = new FormData(email).get("email");
      const saved = await submitEdgeForm(email, "update_email", { target_user: email.dataset.emailForm, email: String(value || "").trim() }, "Login email updated.");
      if (saved) await Promise.all([loadUsers(), loadActivity()]); return;
    }
    if (password) {
      event.preventDefault(); const value = new FormData(password).get("password");
      const saved = await submitEdgeForm(password, "set_password", { target_user: password.dataset.passwordForm, password: String(value || "") }, "Password updated.");
      if (saved) { password.reset(); await loadActivity(); } return;
    }
    if (reset) { event.preventDefault(); const saved = await submitEdgeForm(reset, "send_password_reset", { target_user: reset.dataset.resetPasswordForm }, "Password reset email sent."); if (saved) await loadActivity(); }
  });

  document.querySelector("[data-tracks-table]").addEventListener("submit", async event => {
    event.preventDefault(); const edit = event.target.closest("[data-track-edit-form]"), content = event.target.closest("[data-track-content-form]"), visibility = event.target.closest("[data-track-visibility-form]");
    if (edit) {
      const v = new FormData(edit), saved = await submitForm(edit, "admin_update_track", { p_track: edit.dataset.trackEditForm, p_changes: {
        name: String(v.get("name") || "").trim(), subtitle: String(v.get("subtitle") || ""), description: String(v.get("description") || ""), 
      } }, "Track details updated.");
      if (saved) await Promise.all([loadTracks(), loadOverview()]);
    } else if (content) {
      let pack; try { pack = JSON.parse(String(new FormData(content).get("content_json") || "")); } catch { showMessage("Content JSON is invalid.", "error"); return; }
      if (pack?.format !== "learning-quest-content" || !Array.isArray(pack.modules)) { showMessage('Expected a learning-quest-content JSON object with a "modules" array.', "error"); return; }
      if (!window.confirm("Save the full content pack? Items omitted from the JSON may be deleted.")) return;
      const saved = await submitForm(content, "admin_save_track_content", { p_track: content.dataset.trackContentForm, p_pack: pack }, "Full track content saved.");
      if (saved) await Promise.all([loadTracks(), loadOverview()]);
    } else if (visibility) {
      const values = new FormData(visibility);
      const saved = await submitForm(
        visibility,
        "admin_set_track_visibility",
        { p_track: visibility.dataset.trackVisibilityForm, p_visibility: String(values.get("visibility") || "") },
        "Track visibility updated."
      );
      if (saved) await Promise.all([loadTracks(), loadOverview()]);
    }
  });
  document.querySelector("[data-tracks-table]").addEventListener("click", async event => {
    const toggle = event.target.closest("[data-toggle-track-details]");
    if (toggle) {
      const panel = toggle.closest(".admin-record-card")?.querySelector(".admin-record-details");
      if (panel) {
        panel.hidden = !panel.hidden;
        toggle.setAttribute("aria-expanded", String(!panel.hidden));
        toggle.textContent = panel.hidden ? "Manage track" : "Close management";
      }
      return;
    }
    const archive = event.target.closest("[data-archive-track]");
    if (archive) {
      const value = archive.dataset.archive === "true";
      if (!window.confirm(value ? "Archive this track? Progress is retained." : "Restore this track?")) return;
      setButtonBusy(archive, true, "Updating…");
      try { await rpc("admin_archive_track", { p_track: archive.dataset.archiveTrack, p_archive: value }); showMessage("Track status updated.", "success"); await Promise.all([loadTracks(), loadOverview()]); }
      catch (error) { showRpcError("Could not update track", error); }
      finally { setButtonBusy(archive, false); } return;
    }
    const remove = event.target.closest("[data-delete-track]");
    if (remove) {
      const name = remove.dataset.trackName || "";
      try {
        const impact = await rpc("admin_get_track_deletion_impact", { p_track: remove.dataset.deleteTrack });
        if (!window.confirm(`Permanently delete "${name}"? Users: ${impact.enrolled_users ?? "unknown"}, modules: ${impact.modules ?? "unknown"}, progress records: ${impact.progress_records ?? "unknown"}.`)) return;
        if (window.prompt("Type the exact track name to confirm:") !== name) return;
        setButtonBusy(remove, true, "Deleting…"); await rpc("admin_delete_track", { p_track: remove.dataset.deleteTrack, p_confirmation: name });
        showMessage("Track deleted permanently.", "success"); await Promise.all([loadTracks(), loadOverview()]);
      } catch (error) { showRpcError("Could not delete track", error); }
      finally { setButtonBusy(remove, false); } return;
    }
    const load = event.target.closest("[data-load-track-content]");
    if (load) {
      setButtonBusy(load, true, "Loading…");
      try {
        const detail = await rpc("admin_get_track_details", { p_track: load.dataset.loadTrackContent }), track = detail.track || {};
        const pack = { format: "learning-quest-content", schemaVersion: "1.0.0",
          track: { name: track.name || "", subtitle: track.subtitle || "", description: track.description || "", ownerName: track.owner_display_name || "" },
          modules: (detail.modules || []).map(m => ({ id: m.id, title: m.title, summary: m.summary || "",
            topics: (m.topics || []).map(t => ({ id: t.id, title: t.title, resources: (t.resources || []).map(r => ({ id: r.id, resource_type: r.resource_type, title: r.title, url: r.url || "", content: r.content || "" })) })),
            tasks: (m.tasks || []).map(t => ({ id: t.id, title: t.body })), questions: (m.questions || []).map(q => ({ id: q.id, title: q.body })) }))
        };
        load.closest("form").querySelector('[name="content_json"]').value = JSON.stringify(pack, null, 2);
        showMessage("Track content loaded.", "success");
      } catch (error) { showRpcError("Could not load track content", error); }
      finally { setButtonBusy(load, false); }
    }
  });

  document.querySelector("[data-sign-out]").addEventListener("click", async event => {
    setButtonBusy(event.currentTarget, true, "Signing out…");
    const { error } = await window.FollowTrackAuth.signOut();
    if (error) {
      setButtonBusy(event.currentTarget, false);
      showRpcError("Could not sign out", error);
      return;
    }
    window.location.replace(window.FollowTrackConfig.loginUrl);
  });

  async function start() {
    try { 
      const { data: identity } = await window.FollowTrackAuth.getSession();
      currentUserId = identity?.session?.user?.id || null;

      const { data, error } = await window.FollowTrackAuth.getSession();
      if (error) throw error;
      if (!data.session) return;
      const access = await window.FollowTrackAccess.getCurrentAccess();
      if (access.is_active !== true || access.role !== "super_admin") return;
      const summary = await loadOverview();
      showPendingRegistrationDialog(summary);
    } catch (error) {
      showRpcError("Admin data could not be loaded", error);
    }
  }

  document.querySelector("[data-dismiss-registration-dialog]")?.addEventListener("click", () => {
    document.querySelector("[data-registration-dialog]")?.close();
  });
  document.querySelector("[data-review-registration-dialog]")?.addEventListener("click", () => {
    document.querySelector("[data-registration-dialog]")?.close();
    openSection("users");
    document.querySelector("[data-registration-panel]")?.scrollIntoView({ behavior: "smooth", block: "start" });
  });

  void start();
  window.setInterval(() => {
    if (document.visibilityState !== "visible") return;
    const activePanel = document.querySelector("[data-panel].is-active")?.dataset.panel;
    if (activePanel === "users") void loadRegistrationRequests();
    else void refreshRegistrationSummary().catch(error => console.warn("Registration count refresh failed:", error));
  }, 60000);
})();
