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
    if (name === "users") void loadUsers();
    if (name === "tracks") void loadTracks();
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
  }

  function userLabel(user) {
    const name = user.display_name || user.username || user.email || user.user_id;
    return `${name}${user.email && name !== user.email ? ` · ${user.email}` : ""}`;
  }

  function fillAccessSelects() {
    document.querySelectorAll('[data-account-access-form] select[name="user_id"], [data-track-access-form] select[name="user_id"]').forEach(select => {
      const selected = select.value;
      select.replaceChildren(new Option("Choose a user", ""));
      users.forEach(user => select.add(new Option(userLabel(user), user.user_id)));
      if (users.some(user => user.user_id === selected)) select.value = selected;
    });
    const trackSelect = document.querySelector('[data-track-access-form] select[name="track_id"]');
    const selectedTrack = trackSelect.value;
    trackSelect.replaceChildren(new Option("Choose a track", ""));
    tracks.forEach(track => trackSelect.add(new Option(track.name || track.id, track.id)));
    if (tracks.some(track => track.id === selectedTrack)) trackSelect.value = selectedTrack;
  }

  function renderUsers(items) {
    const body = document.querySelector("[data-users-table]");
    body.replaceChildren();
    if (!items.length) {
      setEmptyRow(body, 6, "No users match these filters.");
      return;
    }
    items.forEach(user => {
      const row = document.createElement("tr");
      const identity = createCell(row, "");
      const name = document.createElement("strong");
      name.textContent = user.display_name || user.username || "Unnamed account";
      const email = document.createElement("small");
      email.textContent = user.email || user.user_id;
      identity.append(name, email);
      createCell(row, formatDate(user.created_at));
      createCell(row, formatDate(user.last_sign_in_at));
      const statusCell = createCell(row, "");
      const badge = document.createElement("span");
      badge.className = "admin-status-pill";
      badge.dataset.status = user.account_status || "active";
      badge.textContent = String(user.account_status || "active").replaceAll("_", " ");
      statusCell.append(badge);
      createCell(row, user.role || "user");
      const actions = createCell(row, "", "admin-row-actions");
      const details = document.createElement("details");
      const summary = document.createElement("summary");
      summary.textContent = "Manage";
      details.append(summary);

      const profileForm = document.createElement("form");
      profileForm.dataset.profileForm = user.user_id;
      [["Display name", "display_name", user.display_name], ["Username", "username", user.username], ["Timezone", "timezone", user.timezone]].forEach(([label, nameKey, value]) => {
        const labelNode = document.createElement("label");
        labelNode.textContent = label;
        const input = document.createElement("input");
        input.name = nameKey;
        input.value = value || "";
        input.maxLength = nameKey === "username" ? 30 : 100;
        labelNode.append(input);
        profileForm.append(labelNode);
      });
      const profileButton = document.createElement("button");
      profileButton.type = "submit";
      profileButton.className = "admin-button secondary";
      profileButton.textContent = "Save profile";
      profileForm.append(profileButton);

      const accessForm = document.createElement("form");
      accessForm.dataset.rowAccessForm = user.user_id;
      const action = document.createElement("select");
      action.name = "action";
      [["activate", "Activate"], ["deactivate", "Deactivate"], ["suspend", "Suspend"], ["restore", "Restore"]].forEach(([value, label]) => {
        action.add(new Option(label, value));
      });
      const reason = document.createElement("input");
      reason.name = "reason";
      reason.placeholder = "Reason (optional)";
      reason.maxLength = 500;
      const accessButton = document.createElement("button");
      accessButton.type = "submit";
      accessButton.className = "admin-button secondary";
      accessButton.textContent = "Apply account action";
      accessForm.append(action, reason, accessButton);

      details.append(profileForm, accessForm);
      actions.append(details);
      body.append(row);
    });
  }

  async function loadUsers() {
    const body = document.querySelector("[data-users-table]");
    body.replaceChildren();
    setEmptyRow(body, 6, "Loading users…");
    try {
      const result = await rpc("admin_list_users", {
        p_search: filters.users.search || null,
        p_status: filters.users.status || null,
        p_role: filters.users.role || null,
        p_limit: pageSize,
        p_offset: pages.users * pageSize
      });
      users = Array.isArray(result?.items) ? result.items : [];
      totals.users = Number(result?.total || 0);
      renderUsers(users);
      document.querySelector("[data-users-count]").textContent = `${totals.users.toLocaleString()} account${totals.users === 1 ? "" : "s"}`;
      document.querySelector("[data-users-page]").textContent = `Page ${pages.users + 1} of ${Math.max(1, Math.ceil(totals.users / pageSize))}`;
      document.querySelector("[data-users-prev]").disabled = pages.users === 0;
      document.querySelector("[data-users-next]").disabled = (pages.users + 1) * pageSize >= totals.users;
      fillAccessSelects();
    } catch (error) {
      showRpcError("Could not load users", error);
      setEmptyRow(body, 6, "User data could not be loaded.");
    }
  }

  function renderTracks(items) {
    const body = document.querySelector("[data-tracks-table]");
    body.replaceChildren();
    if (!items.length) {
      setEmptyRow(body, 6, "No tracks match this search.");
      return;
    }
    items.forEach(track => {
      const row = document.createElement("tr");
      const name = createCell(row, "");
      const strong = document.createElement("strong");
      strong.textContent = track.name || "Untitled track";
      const description = document.createElement("small");
      description.textContent = track.subtitle || track.description || track.id;
      name.append(strong, description);
      createCell(row, track.owner_display_name || track.owner_id);
      createCell(row, track.visibility || "—");
      createCell(row, track.module_count);
      createCell(row, track.enrollment_count);
      createCell(row, track.archived_at ? "Archived" : "Active");
      body.append(row);
    });
  }

  async function loadTracks() {
    const body = document.querySelector("[data-tracks-table]");
    body.replaceChildren();
    setEmptyRow(body, 6, "Loading tracks…");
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
      setEmptyRow(body, 6, "Track data could not be loaded.");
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
    if (profileForm) {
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
      const { data, error } = await window.FollowTrackAuth.getSession();
      if (error) throw error;
      if (!data.session) return;
      const access = await window.FollowTrackAccess.getCurrentAccess();
      if (access.is_active !== true || access.role !== "super_admin") return;
      await loadOverview();
    } catch (error) {
      showRpcError("Admin data could not be loaded", error);
    }
  }

  void start();
})();
