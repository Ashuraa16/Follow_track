(() => {
  "use strict";

  // Human-readable frontend API. Database RPC names stay private to this adapter.
  // Keep the existing RPC contract unchanged until the database migration is planned.
  const getClient = () => {
    const client = window.FollowTrackSupabase?.client;
    if (!client) throw new Error("The Follow Path data service is not ready.");
    return client;
  };

  const call = async (operation, databaseFunction, parameters) => {
    try {
      return await getClient().rpc(databaseFunction, parameters);
    } catch (error) {
      console.error("[Follow Path API] " + operation + " failed", error);
      throw error;
    }
  };

  window.FollowPathApi = Object.freeze({
    access: Object.freeze({
      getCurrentUserPermissions: () =>
        call("Get current user permissions", "get_my_access")
    }),
    tracks: Object.freeze({
      createFromCurriculum: (curriculum) =>
        call("Create learning track from curriculum", "create_my_ai_track_v3", curriculum),
      getContent: (track) =>
        call("Load learning track content", "export_track", track),
      saveContent: (content) =>
        call("Save learning track content", "save_track_content", content)
    })
  });
})();
