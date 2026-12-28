(function () {
  "use strict";

  const client = window.FollowTrackAuth.client;
  const pageSize = 25;
  const status = document.querySelector("[data-admin-status]");
  const pageTitle = document.querySelector("[data-page-title]");
  const pages = { users: 0, tracks: 0, activity: 0 };
  const totals = { users: 0, tracks: 0, activity: 0 };
  const filters = { users: { search: "", status: "", role: "" }, tracks: { search: "" }, activity: { search: "" } };
  let users = [];
  let tracks = []; 
  let currentUserId = null;
  let activeSuperAdminCount = 0;
  let eligibleSuccessors = [];
  let allActiveUsers = [];
  const selectedUsers = new Map();
  const selectedTracks = new Map();


  let adminNotificationChannel = null;
  let adminNotificationItems = [];
  let adminNotificationToastTimer = null;
  let adminApiActivityCount = 0;
  let adminApiActivityTimer = null;
  let adminApiActivityLabel = "Working…";

  function showAdminToast(message, kind = "info", persistent = false) {
    let region = document.querySelector("[data-admin-toast-region]");
    if (!region) {
      region = document.createElement("div");
      region.className = "admin-toast-region";
      region.dataset.adminToastRegion = "true";
      region.setAttribute("role", "status");
      region.setAttribute("aria-live", "polite");
      document.body.append(region);
    }
    region.replaceChildren();
    region.dataset.kind = kind;
    if (kind === "loading") { const spinner = document.createElement("span"); spinner.className = "admin-toast-spinner"; spinner.setAttribute("aria-hidden", "true"); region.append(spinner); }
    const text = document.createElement("span"); text.textContent = message; region.append(text);
    region.classList.add("is-visible");
    window.clearTimeout(adminNotificationToastTimer);
    if (!persistent) adminNotificationToastTimer = window.setTimeout(() => region.classList.remove("is-visible"), kind === "error" ? 7200 : 4200);
  }

  function beginAdminApiActivity(label = "Saving changes…") {
    adminApiActivityCount += 1; adminApiActivityLabel = label;
    window.clearTimeout(adminApiActivityTimer);
    adminApiActivityTimer = window.setTimeout(() => { if (adminApiActivityCount > 0) showAdminToast(adminApiActivityLabel, "loading", true); }, 220);
  }

  function endAdminApiActivity() {
    adminApiActivityCount = Math.max(0, adminApiActivityCount - 1);
    if (adminApiActivityCount === 0) {
      window.clearTimeout(adminApiActivityTimer);
      const region = document.querySelector("[data-admin-toast-region]");
      if (region?.dataset.kind === "loading") region.classList.remove("is-visible");
    }
  }

  function renderAdminNotifications() {
    const list = document.querySelector("[data-admin-notification-list]");
    const count = document.querySelector("[data-admin-notification-count]");
    const unread = adminNotificationItems.filter(item => !item.read_at).length;
    count.textContent = unread > 99 ? "99+" : String(unread);
    count.hidden = unread === 0;
    list.replaceChildren();
    if (!adminNotificationItems.length) {
      const empty = document.createElement("p");
      empty.className = "admin-notification-empty";
      empty.textContent = "You're all caught up.";
      list.append(empty);
      return;
    }
    adminNotificationItems.forEach(item => {
      const link = document.createElement("a");
      link.className = "admin-notification-item";
      if (!item.read_at) link.classList.add("is-unread");
      link.href = item.event_type === "signup_requested" && item.metadata?.email
        ? "/pages/admin/index.html?section=users&search=" + encodeURIComponent(item.metadata.email)
        : item.event_type === "track_submitted"
          ? "/pages/admin/index.html?section=tracks"
          : item.target_path || "/pages/admin/index.html";
      link.dataset.adminNotificationId = item.id;
      const title = document.createElement("strong");
      title.textContent = item.title;
      const message = document.createElement("span");
      message.textContent = item.message;
      const time = document.createElement("time");
      time.dateTime = item.created_at;
      time.textContent = formatDate(item.created_at);
      link.append(title, message, time);
      list.append(link);
    });
  }

  async function loadAdminNotifications() {
    const { data, error } = await client.from("admin_notifications")
      .select("id,event_type,title,message,target_path,metadata,created_at,read_at")
      .in("event_type", ["signup_requested", "track_submitted"]).order("created_at", { ascending: false }).limit(4);
    if (error) throw error;
    adminNotificationItems = Array.isArray(data) ? data : [];
    renderAdminNotifications();
  }

  async function markAdminNotificationRead(id) {
    const { error } = await client.from("admin_notifications")
      .update({ read_at: new Date().toISOString() }).eq("id", id).is("read_at", null);
    if (error) throw error;
    const item = adminNotificationItems.find(entry => entry.id === id);
    if (item) item.read_at = new Date().toISOString();
    renderAdminNotifications();
  }

  async function startAdminNotifications() {
    await loadAdminNotifications();
    if (adminNotificationChannel) return;
    adminNotificationChannel = client.channel("follow-track-admin-notifications")
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "admin_notifications" }, payload => {
        const item = payload.new;
        if (!["signup_requested", "track_submitted"].includes(item.event_type)) return;
        adminNotificationItems = [item, ...adminNotificationItems.filter(existing => existing.id !== item.id)].slice(0, 4);
        renderAdminNotifications();
        showAdminToast(item.title || "New admin activity");
        if (item.event_type === "signup_requested") {
          void Promise.all([loadUsers(), loadOverview()]);
        } else if (item.event_type === "track_submitted" || item.event_type === "track_reviewed") {
          void Promise.all([loadPendingTracks(), loadTracks(), loadOverview()]);
        } else if (item.event_type?.startsWith("account_")) {
          void Promise.all([loadUsers(), loadOverview()]);
        }
      })
      .subscribe(state => {
        const indicator = document.querySelector("[data-admin-live-state]");
        const label = document.querySelector("[data-admin-live-label]");
        const connected = state === "SUBSCRIBED";
        const liveState = connected ? "connected" : (["CHANNEL_ERROR", "TIMED_OUT", "CLOSED"].includes(state) ? "offline" : "reconnecting");
        const message = connected ? "Live updates connected" : (liveState === "offline" ? "Live updates unavailable" : "Reconnecting to live updates");
        if (indicator) {
          indicator.dataset.adminLiveState = liveState;
          indicator.setAttribute("aria-label", message);
          indicator.title = message;
        }
        if (label) label.textContent = message;
      });
  }

  function showMessage(message, kind = "info") {
    status.textContent = message;
    status.dataset.kind = kind;
    status.hidden = !message;
    if (message) showAdminToast(message, kind);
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
    beginAdminApiActivity("Updating the dashboard…");
    try {
      const { data, error } = await client.rpc(name, args);
      if (error) throw error;
      return data;
    } finally { endAdminApiActivity(); }
  }
 
  async function authAction(action, payload = {}) {
    beginAdminApiActivity("Applying account changes…");
    try {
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
    } finally { endAdminApiActivity(); }
  }

  async function submitEdgeForm(form, action, payload, label) {
    const button = form.querySelector('[type="submit"]');
    setButtonBusy(button, true, "Saving…");
    clearMessage();
    try { await authAction(action, payload); showMessage(label, "success"); return true; }
    catch (error) { showRpcError(label, error); return false; }
    finally { setButtonBusy(button, false); }
  }

  function explainAdminError(error) {
    const raw = String(error?.message || error || "").toLowerCase();
    if (/permission denied|row-level security|\\brls\\b|not authorized|forbidden/.test(raw)) return "You do not have permission to complete this action. Refresh the page and try again. If it continues, contact the system administrator.";
    if (/network|fetch failed|failed to fetch|timeout|timed out|load failed/.test(raw)) return "The connection was interrupted. Check your internet connection and try again.";
    if (/foreign key|violates.*constraint|duplicate key|unique constraint/.test(raw)) return "This change conflicts with existing account or track data. Refresh the list and try again. If it continues, contact the system administrator.";
    if (/jwt|token|session|unauthorized|invalid.*token/.test(raw)) return "Your session may have expired. Sign in again, then repeat this action.";
    if (/rate limit|too many requests|429/.test(raw)) return "Too many requests were made in a short time. Wait a moment, then try again.";
    return "We couldn’t complete that request. Please try again. If the problem continues, contact the system administrator.";
  }

  function showRpcError(context, error) {
    console.error(`${context}:`, error);
    showMessage(`${context}. ${explainAdminError(error)}`, "error");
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
    if (name === "users") void Promise.all([loadUsers(), loadTracks()]);
    if (name === "tracks") void Promise.all([loadTracks(), loadUsers(), loadPendingTracks()]);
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
    renderRecentActivity(Array.isArray(data.recent_activity) ? data.recent_activity.slice(0, 4) : []);
    const summaryNode = document.querySelector("[data-admin-plain-summary]");
    try {
      const summary = await rpc("admin_get_plain_summary");
      if (summaryNode) summaryNode.textContent = summary?.summary || "No urgent admin work is waiting.";
    } catch (summaryError) {
      if (summaryNode) summaryNode.textContent = "Your account and track lists are available. Approval summary will retry automatically.";
      console.warn("Could not load the plain-language admin summary:", summaryError);
    }
  }

  function userLabel(user) {
    const name = user.display_name || user.username || user.email || user.user_id;
    return `${name}${user.email && name !== user.email ? ` · ${user.email}` : ""}`;
  }

  function fillAccessSelects() {
    const accountUsers = allActiveUsers.length ? allActiveUsers : users;
    document.querySelectorAll('[data-account-access-form] select[name="user_id"], [data-track-access-form] select[name="user_id"], [data-assign-track-form] select[name="user_id"], [data-admin-import-track-form] select[name="user_id"], [data-admin-popup-assign-user]').forEach(select => {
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

  function updateBulkTrackSelectionUI() {
    const countNode = document.querySelector("[data-selected-track-count]");
    const deleteButton = document.querySelector("[data-bulk-delete-tracks]");
    const selectVisible = document.querySelector("[data-select-visible-tracks]");
    const selectedVisible = tracks.filter(track => selectedTracks.has(track.id)).length;
    const tooManySelected = selectedTracks.size > 50;
    if (countNode) countNode.textContent = tooManySelected
      ? `${selectedTracks.size} selected — maximum 50 per batch`
      : `${selectedTracks.size} selected`;
    if (deleteButton) {
      deleteButton.disabled = selectedTracks.size === 0 || tooManySelected;
      deleteButton.textContent = tooManySelected
        ? "Select 50 tracks or fewer"
        : selectedTracks.size
          ? `Delete selected tracks (${selectedTracks.size})`
          : "Delete selected tracks";
    }
    if (selectVisible) {
      selectVisible.checked = tracks.length > 0 && selectedVisible === tracks.length;
      selectVisible.indeterminate = selectedVisible > 0 && selectedVisible < tracks.length;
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
      const profileMissing = Boolean(user.profile_missing || ["needs_setup", "pending_approval", "pending"].includes(String(user.account_status || "").toLowerCase()));
      const card = document.createElement("article");
      card.className = "admin-record-card" + (profileMissing ? " is-pending-approval" : "");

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
      if (!profileMissing) identity.append(selectorLabel);
      identity.append(identityText);

      const badges = document.createElement("div");
      badges.className = "admin-record-badges";
      const statusBadge = document.createElement("span");
      statusBadge.className = "admin-status-pill";
      statusBadge.dataset.status = profileMissing ? "pending_approval" : (user.account_status || "active");
      statusBadge.textContent = profileMissing ? "Pending approval" : String(user.account_status || "active").replaceAll("_", " ");
      const roleBadge = document.createElement("span");
      roleBadge.className = "admin-role-pill";
      roleBadge.textContent = user.role === "super_admin" ? "Super Admin" : "User";
      if (profileMissing) { badges.append(statusBadge); } else { badges.append(statusBadge, roleBadge); }
      if (user.is_special_user) {
        const specialBadge = document.createElement("span");
        specialBadge.className = "admin-role-pill";
        specialBadge.textContent = "Special User";
        badges.append(specialBadge);
      }
      if (profileMissing) { const quick=document.createElement("div"); quick.className="admin-pending-quick-actions"; const ok=createAdminButton("✓","admin-button primary admin-icon-action"); ok.title="Approve account"; ok.setAttribute("aria-label","Approve account"); ok.dataset.approveUser=user.user_id; const no=createAdminButton("×","admin-button admin-danger admin-icon-action"); no.title="Disapprove and permanently delete account"; no.setAttribute("aria-label","Disapprove account"); no.dataset.disapproveUser=user.user_id; no.dataset.deleteEmail=user.email||""; quick.append(ok,no); badges.append(quick); }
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

      if (profileMissing) {
        meta.hidden = true;
        const more = createAdminButton("View more information", "admin-button secondary admin-pending-more");
        more.setAttribute("aria-expanded", "false");
        more.addEventListener("click", () => {
          meta.hidden = !meta.hidden;
          more.textContent = meta.hidden ? "View more information" : "Hide information";
          more.setAttribute("aria-expanded", String(!meta.hidden));
        });
        const pendingActions = card.querySelector(".admin-pending-quick-actions");
        if (pendingActions) pendingActions.append(more);
        card.append(header, meta);
        list.append(card);
        return;
      }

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
        warning.textContent = "Pending approval: this signup has an Auth identity only. No Follow Path profile or application data exists yet.";
        const repair = createAdminButton("Approve account", "admin-button primary");
        repair.dataset.approveUser = user.user_id;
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

      const specialGroup = createAdminGroup(
        "Special User access",
        "Special Users can submit their own tracks without waiting for approval. This does not grant administrator privileges."
      );
      const specialButton = createAdminButton(
        user.is_special_user ? "Remove Special User access" : "Make Special User",
        "admin-button secondary"
      );
      specialButton.dataset.specialUserAction = user.is_special_user ? "false" : "true";
      specialButton.dataset.targetUser = user.user_id;
      if (profileMissing || user.role === "super_admin" || user.account_status !== "active") {
        specialButton.disabled = true;
      }
      specialGroup.append(specialButton);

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

      grid.append(profileGroup, emailGroup, trackGroup, roleGroup, specialGroup, securityGroup, dangerGroup);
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
      const [roster, firstActivePage] = await Promise.all([
        rpc("admin_list_users", { p_status: "active", p_role: "super_admin", p_limit: 100, p_offset: 0 }),
        rpc("admin_list_users", { p_status: "active", p_limit: 100, p_offset: 0 })
      ]);
      activeSuperAdminCount = Number(roster?.total || 0);
      const activeUserTotal = Number(firstActivePage?.total || 0);
      const remainingPages = Math.ceil(activeUserTotal / 100) - 1;
      const remainingActivePages = remainingPages > 0
        ? await Promise.all(Array.from({ length: remainingPages }, (_, index) =>
            rpc("admin_list_users", { p_status: "active", p_limit: 100, p_offset: (index + 1) * 100 })
          ))
        : [];
      allActiveUsers = [
        ...(Array.isArray(firstActivePage?.items) ? firstActivePage.items : []),
        ...remainingActivePages.flatMap(page => Array.isArray(page?.items) ? page.items : [])
      ];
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
      updateBulkTrackSelectionUI();
      return;
    }

    items.forEach(track => {
      const card = document.createElement("article");
      card.className = "admin-record-card admin-track-card" + (track.approval_status && !["approved", "published"].includes(String(track.approval_status).toLowerCase()) ? " is-pending-review" : "");

      const header = document.createElement("div");
      header.className = "admin-record-header";
      const identity = document.createElement("div");
      identity.className = "admin-record-identity admin-record-identity-with-select";
      const selectorLabel = document.createElement("label");
      selectorLabel.className = "admin-record-select";
      selectorLabel.title = "Select this track for bulk deletion.";
      const selector = document.createElement("input");
      selector.type = "checkbox";
      selector.dataset.selectTrack = track.id;
      selector.checked = selectedTracks.has(track.id);
      selector.setAttribute("aria-label", `Select ${track.name || "track"} for bulk deletion`);
      const selectorText = document.createElement("span");
      selectorText.textContent = "Select";
      selectorLabel.append(selector, selectorText);
      const identityText = document.createElement("div");
      identityText.className = "admin-record-identity-text";
      const name = document.createElement("strong");
      name.textContent = track.name || "Untitled track";
      const subtitle = document.createElement("small");
      subtitle.textContent = track.subtitle || track.description || "No description";
      identityText.append(name, subtitle);
      identity.append(selectorLabel, identityText);

      const badges = document.createElement("div");
      badges.className = "admin-record-badges";
      const visibility = document.createElement("span");
      visibility.className = "admin-role-pill";
      visibility.textContent = "Admin assigned access";
      const state = document.createElement("span");
      state.className = "admin-status-pill";
      state.dataset.status = track.archived_at ? "deactivated" : "active";
      state.textContent = track.archived_at ? "Archived" : "Active";
      const approval = document.createElement("span");
      approval.className = "admin-status-pill";
      approval.dataset.status = track.approval_status || "approved";
      approval.textContent = String(track.approval_status || "approved").replaceAll("_", " ");
      badges.append(visibility, state, approval);
      if (track.approval_status && !["approved","published"].includes(String(track.approval_status).toLowerCase())) { const quick=document.createElement("div"); quick.className="admin-pending-quick-actions"; const ok=createAdminButton("✓","admin-button primary admin-icon-action"); ok.title="Approve track"; ok.setAttribute("aria-label","Approve track"); ok.dataset.quickReviewTrack=track.id; ok.dataset.quickReviewAction="approve"; const no=createAdminButton("×","admin-button admin-danger admin-icon-action"); no.title="Disapprove track"; no.setAttribute("aria-label","Disapprove track"); no.dataset.quickReviewTrack=track.id; no.dataset.quickReviewAction="reject"; quick.append(ok,no); badges.append(quick); }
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

      const pendingTrack = track.approval_status && !["approved", "published"].includes(String(track.approval_status).toLowerCase());
      if (pendingTrack) {
        identity.replaceChildren(identityText);
        const pendingActions = card.querySelector(".admin-pending-quick-actions");
        badges.replaceChildren(approval);
        if (pendingActions) badges.append(pendingActions);
        meta.hidden = true;
        const more = createAdminButton("View more information", "admin-button secondary admin-pending-more");
        more.setAttribute("aria-expanded", "false");
        more.addEventListener("click", () => {
          meta.hidden = !meta.hidden;
          more.textContent = meta.hidden ? "View more information" : "Hide information";
          more.setAttribute("aria-expanded", String(!meta.hidden));
        });
        if (pendingActions) pendingActions.append(more);
        card.append(header, meta);
        list.append(card);
        return;
      }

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

      grid.append(editGroup, contentGroup);
      details.append(grid, controls);
      card.append(header, meta, details);
      list.append(card);
    });
    updateBulkTrackSelectionUI();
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

  function renderPendingTracks(items) {
    const list = document.querySelector("[data-pending-tracks-table]");
    list.replaceChildren();
    if (!items.length) {
      setDirectoryMessage(list, "No tracks are waiting for approval.");
      return;
    }
    items.forEach(track => {
      const card = document.createElement("article");
      card.className = "admin-record-card admin-track-card is-pending-review";
      const header = document.createElement("div");
      header.className = "admin-record-header";
      const identity = document.createElement("div");
      identity.className = "admin-record-identity";
      const name = document.createElement("strong");
      name.textContent = track.name || "Untitled submission";
      const subtitle = document.createElement("small");
      subtitle.textContent = track.subtitle || track.description || "No description supplied.";
      identity.append(name, subtitle);
      const badges = document.createElement("div");
      badges.className = "admin-record-badges";
      const state = document.createElement("span");
      state.className = "admin-status-pill";
      state.dataset.status = "pending";
      state.textContent = "Awaiting review";
      badges.append(state);
      header.append(identity, badges);
      const meta = document.createElement("div");
      meta.className = "admin-record-meta";
      [["Submitted by", track.owner_display_name || track.owner_id || "Unknown user"],
       ["Modules", track.module_count ?? 0], ["Activities", track.activity_count ?? 0],
       ["Submitted", formatDate(track.submitted_at || track.created_at)]].forEach(([label, value]) => {
        const item = document.createElement("span");
        const caption = document.createElement("small");
        caption.textContent = label;
        const content = document.createElement("strong");
        content.textContent = String(value);
        item.append(caption, content);
        meta.append(item);
      });
      const description = document.createElement("p");
      description.className = "admin-empty-state";
      description.textContent = track.description || "No additional description.";
      const actions = document.createElement("div");
      actions.className = "admin-track-controls";
      const approve = createAdminButton("Approve and assign", "admin-button primary");
      approve.dataset.reviewTrack = track.id;
      approve.dataset.reviewAction = "approve";
      const reject = createAdminButton("Reject submission", "admin-button admin-danger");
      reject.dataset.reviewTrack = track.id;
      reject.dataset.reviewAction = "reject";
      actions.append(approve, reject);
      card.append(header, meta, description, actions);
      list.append(card);
    });
  }

  async function loadPendingTracks() {
    const body = document.querySelector("[data-pending-tracks-table]");
    setDirectoryMessage(body, "Loading pending submissions…");
    try {
      const result = await rpc("admin_list_pending_tracks", { p_limit: 100, p_offset: 0 });
      const items = Array.isArray(result?.items) ? result.items : [];
      const total = Number(result?.total || 0);
      document.querySelector("[data-pending-track-count]").textContent =
        `${total.toLocaleString()} submission${total === 1 ? "" : "s"} awaiting review`;
      renderPendingTracks(items);
    } catch (error) {
      showRpcError("Could not load pending track submissions", error);
      setDirectoryMessage(body, "Pending submissions could not be loaded. Check the status message above.");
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
        p_limit: 4,
        p_offset: 0
      });
      const items = Array.isArray(result) ? result : [];
      totals.activity = items.length;
      renderActivity(items);
      document.querySelector("[data-activity-page]").textContent = `Page ${pages.activity + 1}`;
      document.querySelector("[data-activity-prev]").disabled = pages.activity === 0;
      document.querySelector("[data-activity-next]").disabled = true;
      document.querySelector("[data-activity-prev]").disabled = true;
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
      await Promise.all([loadOverview(), loadAdminNotifications()]);
      const activeSection = document.querySelector("[data-panel].is-active")?.dataset.panel;
      if (activeSection === "users") await loadUsers();
      if (activeSection === "tracks") await Promise.all([loadTracks(), loadPendingTracks()]);
      if (activeSection === "activity") await loadActivity();
      showMessage("Data synced.", "success");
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
    selectedTracks.clear();
    pages.tracks = 0;
    void loadTracks();
  });
  document.querySelector("[data-activity-filters]").addEventListener("submit", event => {
    event.preventDefault();
    filters.activity.search = String(new FormData(event.currentTarget).get("search") || "").trim();
    pages.activity = 0;
    void loadActivity();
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
        email: String(values.get("email") || "").trim().toLowerCase(), password: String(values.get("password") || ""), track_id: String(values.get("track_id") || "") || undefined, special_user: String(values.get("account_type") || "user") === "special_user" });
      form.reset(); document.querySelector("[data-create-user-panel]").open = false; showMessage(String(values.get("account_type") || "user") === "special_user" ? "Special User account created." : "User account created.", "success"); await loadUsers();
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
      showMessage("Choose a non-empty Follow Path file first.", "error");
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
      if (!pack || pack.format !== "follow-track-curriculum") errors.push("Unsupported curriculum format.");
      if (Number(pack?.schemaVersion) !== 3) errors.push("The file must use curriculum schema version 3.");
      if (String(pack?.promptVersion || "") !== "7.0") errors.push("The file must use Follow Path prompt version 7.0.");
      if (!pack?.track || typeof pack.track.name !== "string" || !pack.track.name.trim()) errors.push("A track name is required.");
      if (!Array.isArray(pack?.modules) || !pack.modules.length) errors.push("At least one module is required.");
      if (Array.isArray(pack?.modules)) {
        pack.modules.forEach((module, index) => {
          if (!module || typeof module.title !== "string" || !module.title.trim()) errors.push("Module " + (index + 1) + " needs a title.");
          if (!Array.isArray(module?.sections) || !module.sections.length) errors.push("Module " + (index + 1) + " needs at least one section.");
          (module?.sections || []).forEach((section, sectionIndex) => {
            if (!Array.isArray(section?.topics) || !section.topics.length) errors.push("Module " + (index + 1) + ", section " + (sectionIndex + 1) + " needs at least one activity.");
          });
        });
      }
      if (errors.length) throw new Error(errors.join(" "));
      const { data, error } = await client.rpc("admin_import_ai_track_v4", { p_curriculum: pack });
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
      await Promise.all([loadTracks(), loadPendingTracks(), loadOverview()]);
    } catch (error) {
      console.error("Admin track import failed:", error);
      showRpcError(trackId ? "Track imported but follow-up failed" : "Track import failed", error);
    } finally {
      setButtonBusy(button, false);
    }
  });

  function buildAdminTrackPrompt() {
    return [
      "ROLE: Follow Path senior curriculum architect and evidence-based learning designer.",
      "Create a complete, realistic learning track from the supplied goal, learner level, time budget and constraints. Research current resources when needed. Do not invent citations, URLs, certification requirements or job guarantees.",
      "",
      "INPUT: [Insert learning goal, audience, starting level, target outcome, available time and constraints.]",
      "",
      "DESIGN RULES:",
      "- Design an ordered journey from prerequisites through foundations, practice, advanced work and a capstone.",
      "- Use modules -> sections -> one ordered activities stream. The schema calls the activity array topics[], but it contains every activity type, not only explanatory topics.",
      "- Interleave teaching topics, challenges, interview questions, exercises, coding tasks, projects, simulations and practical work in the order that best supports learning.",
      "- Never group the whole curriculum into category-only sections such as Topics, Challenge Lab or Build & Apply. Sections represent learning phases or themes; category filters are views of the same route.",
      "- Every required activity needs measurable completion criteria and at least one relevant verified HTTPS resource.",
      "- Keep IDs as unique UUIDs. Keep keys globally unique lowercase semantic slugs. Positions are zero-based and contiguous within each parent.",
      "- Use only these activity types: topic, subtopic, lesson, concept, challenge, interview_question, question, exercise, drill, coding_task, project, simulation, research_task, checkpoint, reflection, practical_task, reading, video, quiz, field_practice, review, other.",
      "- Dependencies must reference existing keys and must not contain cycles.",
      "- Do not include progress, XP, streaks, league points, achievements, rewards, user IDs, database IDs or database implementation details.",
      "",
      "OUTPUT: Return only valid JSON, no Markdown fences or commentary.",
      "{",
      '  "format":"follow-track-curriculum",',
      '  "schemaVersion":3,',
      '  "promptVersion":"7.0",',
      '  "track":{"name":"Track name","subtitle":"Outcome-focused subtitle","description":"One-sentence description","domain":"Subject domain","goal":"Learner goal","desiredOutcome":"Demonstrable outcome","startingLevel":"Starting level","assumptions":[],"estimatedDurationMinutes":0,"recommendedWeeklyMinutes":0,"successCriteria":[],"examTargets":[]},',
      '  "modules":[{"id":"UUID","key":"module-foundations","title":"Module title","summary":"Outcome","position":0,"estimatedMinutes":120,"prerequisiteModuleKeys":[],"sections":[{"id":"UUID","key":"module-foundations-core","title":"Section title","summary":"Section outcome","position":0,"estimatedMinutes":60,"prerequisiteSectionKeys":[],"topics":[{"id":"UUID","key":"python-first-program","type":"topic","title":"Specific activity","description":"Clear learning content","position":0,"estimatedMinutes":20,"required":true,"completionCriteria":["Observable evidence"],"content":{"instructions":"What to learn or do"},"resources":[{"title":"Official resource","provider":"Publisher","url":"https://example.com/resource","resourceType":"documentation","access":"free","verification":"unverified","whyRelevant":"Supports this activity"}],"dependsOnKeys":[]}]}]}],',
      '  "globalResources":[],',
      '  "assessmentPlan":{"diagnostic":null,"checkpoints":[],"finalEvidence":[]},',
      '  "generationNotes":{"structureRationale":"Why the sequence works","coverageChecks":[],"limitations":[]}',
      "}",
      "",
      "VALIDATION:",
      "- format must be follow-track-curriculum, schemaVersion must be 3 and promptVersion must be 7.0.",
      "- Include all required track fields, at least one module, one section per module and one activity per section.",
      "- Each module, section and activity must have a valid unique UUID id and a globally unique semantic key.",
      "- Each required activity must have non-empty completionCriteria and at least one complete resource object with an HTTPS URL.",
      "- Return one complete JSON document without trailing commas or truncated arrays."
    ].join("\n");
  }
  document.querySelector("[data-copy-track-prompt]").addEventListener("click", async () => {
    const prompt = buildAdminTrackPrompt();
    try {
      await navigator.clipboard.writeText(prompt);
      showMessage("AI track creation prompt copied. Paste it into your preferred AI assistant.", "success");
    } catch (error) {
      const area = document.createElement("textarea");
      area.value = prompt;
      area.className = "admin-json-editor";
      area.setAttribute("aria-label", "AI track creation prompt");
      area.style.position = "fixed";
      area.style.opacity = "0";
      document.body.append(area);
      area.select();
      const copied = document.execCommand("copy");
      area.remove();
      showMessage(copied ? "AI track creation prompt copied." : "Clipboard access was blocked. Use Download AI track prompt instead.", copied ? "success" : "error");
    }
  });

  document.querySelector("[data-download-track-prompt]").addEventListener("click", () => {
    const prompt = buildAdminTrackPrompt();
    const blob = new Blob([prompt], { type: "text/plain;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "follow-track-ai-track-prompt.txt";
    document.body.append(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    showMessage("AI track creation prompt downloaded.", "success");
  });

  document.querySelector("[data-open-full-track-creator]").addEventListener("click", () => {
if (!window.FollowPath?.open) { showMessage("The guided track creator could not be initialized. Refresh the page and try again.", "error"); return; }
window.FollowPath.open();
});
document.addEventListener("followpath:import", async event => {
const detail = event.detail || {};
if (!detail.payload || typeof detail.resolve !== "function" || typeof detail.reject !== "function") return;
try {
const trackId = await rpc("create_my_ai_track_v7", { p_curriculum: detail.payload });
const targetUser = document.querySelector("[data-admin-popup-assign-user]")?.value || "";
if (targetUser && targetUser !== currentUserId) await rpc("admin_link_user_track", { p_user: targetUser, p_track: trackId });
detail.resolve(trackId);
showMessage(targetUser && targetUser !== currentUserId ? "Track validated, created, and assigned successfully." : "Track validated and created in your Super Admin library.", "success");
await Promise.all([loadTracks(), loadPendingTracks(), loadOverview(), loadActivity()]);
} catch (error) { detail.reject(error); showRpcError("Could not create the learning track", error); }
});
  document.querySelector("[data-assign-track-form]").addEventListener("submit", async event => {
    event.preventDefault(); const form = event.currentTarget, values = new FormData(form);
    const saved = await submitForm(form, "admin_link_user_track", { p_user: String(values.get("user_id") || ""), p_track: String(values.get("track_id") || "") }, "Track assigned to user.");
    if (saved) { form.reset(); await Promise.all([loadUsers(), loadOverview()]); }
  });

  document.querySelector("[data-tracks-table]").addEventListener("change", event => {
    const checkbox = event.target.closest("[data-select-track]");
    if (!checkbox) return;
    const track = tracks.find(item => item.id === checkbox.dataset.selectTrack);
    if (!track) { checkbox.checked = false; return; }
    if (checkbox.checked) selectedTracks.set(track.id, { id: track.id, name: track.name || "Untitled track" });
    else selectedTracks.delete(track.id);
    updateBulkTrackSelectionUI();
  });

  document.querySelector("[data-select-visible-tracks]").addEventListener("change", event => {
    tracks.forEach(track => {
      if (event.currentTarget.checked) selectedTracks.set(track.id, { id: track.id, name: track.name || "Untitled track" });
      else selectedTracks.delete(track.id);
    });
    renderTracks(tracks);
  });

  document.querySelector("[data-bulk-delete-tracks]").addEventListener("click", async event => {
    const button = event.currentTarget;
    const targets = Array.from(selectedTracks.values());
    if (!targets.length) return;
    if (!window.confirm(`Permanently delete ${targets.length} selected track${targets.length === 1 ? "" : "s"} and all associated memberships, learning content, progress, and track activity? This cannot be undone.`)) return;
    setButtonBusy(button, true, `Deleting ${targets.length} tracks…`);
    clearMessage();
    try {
      const result = await rpc("admin_bulk_delete_tracks", { p_tracks: targets.map(track => track.id) });
      const deleted = Array.isArray(result?.deleted) ? result.deleted : [];
      deleted.forEach(item => selectedTracks.delete(item.track_id));
      showMessage(`Permanently deleted ${Number(result?.deleted_count || deleted.length)} selected track(s).`, "success");
      await Promise.all([loadTracks(), loadPendingTracks(), loadOverview(), loadActivity()]);
    } catch (error) {
      showRpcError("Bulk track deletion failed", error);
      await Promise.all([loadTracks(), loadPendingTracks()]);
    } finally {
      setButtonBusy(button, false);
      updateBulkTrackSelectionUI();
    }
  });

  document.querySelector("[data-tracks-table]").addEventListener("click", async event => { const b=event.target.closest("[data-quick-review-track]"); if(!b)return; const id=b.dataset.quickReviewTrack,action=b.dataset.quickReviewAction,title=tracks.find(x=>x.id===id)?.name||"this track"; if(!window.confirm(action==="approve"?"Approve "+title+" and assign it to its creator?":"Disapprove "+title+"? The creator will be notified."))return; setButtonBusy(b,true,action==="approve"?"Approving…":"Rejecting…"); try { await rpc("admin_review_track",{p_track:id,p_action:action,p_reason:action==="reject"?"Disapproved by Super Admin":null}); showMessage(action==="approve"?"Track approved and assigned.":"Track disapproved. The creator will be notified.","success"); await Promise.all([loadPendingTracks(),loadTracks(),loadOverview(),loadActivity()]); } catch(error){showRpcError("Could not review track",error);} finally{setButtonBusy(b,false);} });
  document.querySelector("[data-pending-tracks-table]").addEventListener("click", async event => {
    const actionButton = event.target.closest("[data-review-track]");
    if (!actionButton) return;
    const trackId = actionButton.dataset.reviewTrack;
    const action = actionButton.dataset.reviewAction;
    const title = actionButton.closest(".admin-record-card")?.querySelector("strong")?.textContent || "this submission";
    if (action === "approve" && !window.confirm(`Approve "${title}" and assign it to its creator? It will appear in their library after their next login.`)) return;
    let reason = null;
    if (action === "reject") {
      if (!window.confirm(`Reject "${title}"? The creator will not receive access to this track.`)) return;
      reason = window.prompt("Optional feedback for the creator:") || null;
    }
    setButtonBusy(actionButton, true, action === "approve" ? "Approving…" : "Rejecting…");
    try {
      await rpc("admin_review_track", { p_track: trackId, p_action: action, p_reason: reason });
      showMessage(action === "approve"
        ? `Approved "${title}" and assigned it to its creator.`
        : `Rejected "${title}".`, "success");
      await Promise.all([loadPendingTracks(), loadTracks(), loadOverview(), loadActivity()]);
    } catch (error) {
      showRpcError("Could not review track submission", error);
      await loadPendingTracks();
    } finally {
      setButtonBusy(actionButton, false);
    }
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
        const opening = panel.hidden;
        document.querySelectorAll("[data-users-table] .admin-record-details").forEach(other => { other.hidden = true; });
        document.querySelectorAll("[data-users-table] [data-toggle-user-details]").forEach(button => {
          button.setAttribute("aria-expanded", "false");
          button.textContent = "Manage account";
        });
        panel.hidden = !opening;
        toggle.setAttribute("aria-expanded", String(opening));
        toggle.textContent = opening ? "Close management" : "Manage account";
      }
      return;
    }
    const disapproveUser = event.target.closest("[data-disapprove-user]");
    if (disapproveUser) { const email=disapproveUser.dataset.deleteEmail||"this pending signup"; if(!window.confirm("Disapprove "+email+"? They will be notified, signed out of the learning workspace, and shown the offline-learning option if they sign in again.")) return; setButtonBusy(disapproveUser,true,"Disapproving…"); clearMessage(); try { await authAction("disapprove_user",{target_user:disapproveUser.dataset.disapproveUser}); showMessage("Account disapproved. The user will be notified and their sign-in will be restricted.","success"); await Promise.all([loadUsers(),loadOverview(),loadActivity()]); } catch(error) { showRpcError("Could not disapprove signup",error); } finally { setButtonBusy(disapproveUser,false); } return; }
    const approveUser = event.target.closest("[data-approve-user]");
    if (approveUser) {
      if (!window.confirm("Approve this signup? This creates the user's Follow Path profile and enables application access.")) return;
      setButtonBusy(approveUser, true, "Approving…");
      try {
        await rpc("admin_approve_user", { p_user: approveUser.dataset.approveUser });
        showMessage("Account approved. The user can now access Follow Path.", "success");
        await Promise.all([loadUsers(), loadOverview(), loadActivity()]);
      } catch (error) {
        showRpcError("Could not approve account", error);
      } finally {
        setButtonBusy(approveUser, false);
      }
      return;
    }
    const special = event.target.closest("[data-special-user-action]");
    if (special) {
      const id = special.dataset.targetUser;
      const enabled = special.dataset.specialUserAction === "true";
      const user = users.find(item => item.user_id === id);
      const name = user?.display_name || user?.email || "this account";
      if (!window.confirm(enabled
        ? `Make ${name} a Special User? Their future track submissions will be approved automatically.`
        : `Remove Special User access from ${name}? Future submissions will require approval again.`)) return;
      setButtonBusy(special, true, "Updating…");
      try {
        await rpc("admin_set_special_user", { p_user: id, p_enabled: enabled });
        showMessage(enabled ? "Special User access granted." : "Special User access removed.", "success");
        await Promise.all([loadUsers(), loadActivity()]);
      } catch (error) {
        showRpcError("Could not update Special User access", error);
      } finally {
        setButtonBusy(special, false);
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
    event.preventDefault(); const edit = event.target.closest("[data-track-edit-form]"), content = event.target.closest("[data-track-content-form]");
    if (edit) {
      const v = new FormData(edit), saved = await submitForm(edit, "admin_update_track", { p_track: edit.dataset.trackEditForm, p_changes: {
        name: String(v.get("name") || "").trim(), subtitle: String(v.get("subtitle") || ""), description: String(v.get("description") || ""), 
      } }, "Track details updated.");
      if (saved) await Promise.all([loadTracks(), loadOverview()]);
    } else if (content) {
      let pack; try { pack = JSON.parse(String(new FormData(content).get("content_json") || "")); } catch { showMessage("Content JSON is invalid.", "error"); return; }
      if (pack?.format !== "follow-track-curriculum" || Number(pack.schemaVersion) !== 3 || !Array.isArray(pack.modules)) {
        showMessage('Expected a validated Follow Path curriculum (schemaVersion 3, canonical storage V4).', "error"); return;
      }
      if (!window.confirm("Save this canonical curriculum? Activities omitted from the JSON will be removed from the track.")) return;
      const saved = await submitForm(content, "save_ai_track_v4", {
        p_track_id: content.dataset.trackContentForm,
        p_curriculum: pack
      }, "Canonical V4 track content saved.");
      if (saved) await Promise.all([loadTracks(), loadOverview()]);
    }
  });
  document.querySelector("[data-tracks-table]").addEventListener("click", async event => {
    const toggle = event.target.closest("[data-toggle-track-details]");
    if (toggle) {
      const panel = toggle.closest(".admin-record-card")?.querySelector(".admin-record-details");
      if (panel) {
        const opening = panel.hidden;
        document.querySelectorAll("[data-tracks-table] .admin-record-details").forEach(other => { other.hidden = true; });
        document.querySelectorAll("[data-tracks-table] [data-toggle-track-details]").forEach(button => {
          button.setAttribute("aria-expanded", "false");
          button.textContent = "Manage track";
        });
        panel.hidden = !opening;
        toggle.setAttribute("aria-expanded", String(opening));
        toggle.textContent = opening ? "Close management" : "Manage track";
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
        const detail = await rpc("admin_get_track_details_v4", { p_track: load.dataset.loadTrackContent });
        const pack = detail.curriculum;
        if (!pack || pack.format !== "follow-track-curriculum") throw new Error("Supabase did not return a canonical V4 curriculum.");
        load.closest("form").querySelector('[name="content_json"]').value = JSON.stringify(pack, null, 2);
        showMessage("Track content loaded.", "success");
      } catch (error) { showRpcError("Could not load track content", error); }
      finally { setButtonBusy(load, false); }
    }
  });

  document.addEventListener("click", event => {
    const wrap = document.querySelector(".admin-notification-wrap");
    const panel = document.querySelector("[data-admin-notification-panel]");
    const toggle = document.querySelector("[data-admin-notification-toggle]");
    if (wrap && panel && !wrap.contains(event.target) && !panel.hidden) {
      panel.hidden = true;
      toggle.setAttribute("aria-expanded", "false");
    }
  });
  document.addEventListener("keydown", event => {
    if (event.key !== "Escape") return;
    const panel = document.querySelector("[data-admin-notification-panel]");
    const toggle = document.querySelector("[data-admin-notification-toggle]");
    if (panel && !panel.hidden) {
      panel.hidden = true;
      toggle.setAttribute("aria-expanded", "false");
      toggle.focus();
    }
  });
  document.querySelector("[data-admin-notification-toggle]").addEventListener("click", () => {
    const panel = document.querySelector("[data-admin-notification-panel]");
    const open = panel.hidden;
    panel.hidden = !open;
    document.querySelector("[data-admin-notification-toggle]").setAttribute("aria-expanded", String(open));
    if (open) void loadAdminNotifications().catch(error => showRpcError("Could not load notifications", error));
  });
  document.querySelector("[data-admin-notification-list]").addEventListener("click", async event => {
    const link = event.target.closest("[data-admin-notification-id]");
    if (!link) return;
    event.preventDefault();
    try { await markAdminNotificationRead(link.dataset.adminNotificationId); }
    catch (error) { showRpcError("Could not mark notification as read", error); }
    window.location.assign(link.href);
  });
  document.querySelector("[data-admin-notification-mark-all]").addEventListener("click", async () => {
    try {
      const ids = adminNotificationItems.filter(item => !item.read_at).map(item => item.id);
      if (ids.length) {
        const { error } = await client.from("admin_notifications").update({ read_at: new Date().toISOString() }).in("id", ids);
        if (error) throw error;
      }
      adminNotificationItems.forEach(item => { item.read_at ||= new Date().toISOString(); });
      renderAdminNotifications();
    } catch (error) { showRpcError("Could not clear unread notifications", error); }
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

let adminDataSyncChannel = null;
function startAutomaticAdminSync() {
if (adminDataSyncChannel) return;
const refreshVisibleData = async () => {
if (document.visibilityState === "hidden") return;
try {
await loadOverview();
const active = document.querySelector("[data-panel].is-active")?.dataset.panel;
if (active === "users") await loadUsers();
if (active === "tracks") await Promise.all([loadTracks(), loadPendingTracks()]);
if (active === "activity") await loadActivity();
} catch (error) { console.warn("Automatic Super Admin refresh will retry:", error?.message || error); }
};
adminDataSyncChannel = client.channel("follow-path-admin-live-data")
.on("postgres_changes", { event: "*", schema: "public", table: "learning_tracks" }, () => void refreshVisibleData())
.on("postgres_changes", { event: "*", schema: "public", table: "user_tracks" }, () => void refreshVisibleData())
.on("postgres_changes", { event: "*", schema: "public", table: "profiles" }, () => void refreshVisibleData())
.subscribe();
window.setInterval(refreshVisibleData, 60000);
document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") void refreshVisibleData(); });
}

  async function start() {
    try { 
      const { data: identity } = await window.FollowTrackAuth.getSession();
      currentUserId = identity?.session?.user?.id || null;

      const { data, error } = await window.FollowTrackAuth.getSession();
      if (error) throw error;
      if (!data.session) return;
      const access = await window.FollowTrackAccess.getCurrentAccess();
      if (access.is_active !== true || access.role !== "super_admin") return;
      await Promise.all([loadOverview(), startAdminNotifications()]);
      startAutomaticAdminSync();
      const params = new URLSearchParams(window.location.search);
      const requestedSection = params.get("section");
      const focusId = params.get("focus");
      if (requestedSection === "users") filters.users.search = params.get("search") || focusId || "";
      if (requestedSection === "tracks") filters.tracks.search = params.get("search") || "";
      if (["overview", "users", "tracks", "access", "activity"].includes(requestedSection)) {
        openSection(requestedSection);
      }
    } catch (error) {
      showRpcError("Admin data could not be loaded", error);
    }
  }

  void start();
})();
