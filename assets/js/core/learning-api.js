(() => {
  "use strict";

  // Readable frontend API. Database RPC names are isolated in this adapter.
  // All track content and activity progress use canonical Supabase storage V4.
  const client = () => {
    const value = window.FollowTrackSupabase?.client;
    if (!value) throw new Error("The Follow Path data service is not ready.");
    return value;
  };

  const call = async (operation, databaseFunction, parameters) => {
    try {
      return await client().rpc(databaseFunction, parameters);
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
        call("Create learning track from curriculum", "create_my_ai_track_v4", { p_curriculum: curriculum }),
      getContent: (track) =>
        call("Load canonical V4 learning track content", "export_track_v4", track),
      saveContent: (trackId, curriculum) =>
        call("Save canonical V4 learning track content", "save_ai_track_v4", { p_track_id: trackId, p_curriculum: curriculum })
    })
  });
})();