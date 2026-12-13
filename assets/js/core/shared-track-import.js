(function () {
  "use strict";
  const CODE_RE = /^[0-9A-Za-z]{8}$/;
  const TRACK_ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const STORAGE_KEY = "ft_import";

  function getPendingCode() {
    const queryCode = new URLSearchParams(window.location.search).get("import");
    if (CODE_RE.test(queryCode || "")) return queryCode;
    try {
      const storedCode = window.sessionStorage.getItem(STORAGE_KEY);
      if (CODE_RE.test(storedCode || "")) return storedCode;
      if (storedCode) window.sessionStorage.removeItem(STORAGE_KEY);
    } catch (_) {}
    return null;
  }

  function rememberCode(code) {
    if (!CODE_RE.test(code || "")) throw new Error("This share link is invalid.");
    try {
      window.sessionStorage.setItem(STORAGE_KEY, code);
    } catch (_) {}
  }

  function clearCode() {
    try {
      window.sessionStorage.removeItem(STORAGE_KEY);
    } catch (_) {}
  }

  async function importTrack(code) {
    if (!CODE_RE.test(code || "")) throw new Error("This share link is invalid.");
    const client = window.FollowTrackSupabase && window.FollowTrackSupabase.client;
    if (!client || typeof client.rpc !== "function") {
      throw new Error("The Follow Track Supabase client is unavailable.");
    }

    const { data, error } = await client.rpc("resolve_track_share_for_member", { p_code: code });
    if (error) {
      if (error.code === "42501" || /not assigned|does not have access/i.test(String(error.message || ""))) {
        const denied = new Error("This track is not assigned to your account. Ask the Super Admin to grant access; a share code cannot grant access.");
        denied.code = "42501";
        throw denied;
      }
      if (error.code === "P0002") {
        const invalid = new Error("This share link is invalid, inactive, or has been revoked.");
        invalid.code = "P0002";
        throw invalid;
      }
      throw error;
    }
    if (typeof data !== "string" || !TRACK_ID_RE.test(data)) {
      throw new Error("The shared track could not be imported.");
    }
    clearCode();
    return data;
  }

  window.FollowTrackShareImport = Object.freeze({
    getPendingCode,
    rememberCode,
    clearCode,
    importTrack
  });
})();
