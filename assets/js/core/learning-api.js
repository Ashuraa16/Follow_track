(() => {
  "use strict";

  // V8-first API with a compatibility path for databases that have not yet
  // received the additive V8 migration. The V7 schema stores section references
  // under taskSections; the UI always receives learningSections.
  const client = () => {
    const value = window.FollowTrackSupabase?.client;
    if (!value) throw new Error("The Follow Path data service is not ready.");
    return value;
  };

  const rpc = (name, parameters) => client().rpc(name, parameters);
  const missingFunction = error => {
    const message = String(error?.message || error?.details || "");
    return error?.code === "PGRST202" || error?.code === "42883" ||
      /could not find the function|schema cache|does not exist/i.test(message);
  };
  const toV7 = curriculum => ({
    ...curriculum,
    promptVersion: "7.0",
    modules: (curriculum.modules || []).map(module => ({
      ...module,
      taskSections: Array.isArray(module.learningSections) ? module.learningSections : (module.taskSections || []),
      learningSections: undefined
    })).map(module => { delete module.learningSections; return module; })
  });
  const fromV7 = pack => {
    if (!pack || !Array.isArray(pack.modules)) return pack;
    return {
      ...pack,
      promptVersion: "8.0",
      schemaVersion: Number(pack.schemaVersion) >= 4 ? Number(pack.schemaVersion) : 7,
      modules: pack.modules.map(module => ({
        ...module,
        learningSections: Array.isArray(module.learningSections) ? module.learningSections : (module.taskSections || [])
      })).map(module => { delete module.taskSections; return module; })
    };
  };
  const v8ThenV7 = async (v8Name, v7Name, params, fallbackParams, mapResult) => {
    const first = await rpc(v8Name, params);
    if (!first.error) return { data: mapResult ? mapResult(first.data) : first.data, error: null };
    if (!missingFunction(first.error)) return first;
    const fallback = await rpc(v7Name, fallbackParams);
    if (fallback.error) return fallback;
    return { data: mapResult ? mapResult(fallback.data) : fallback.data, error: null };
  };

  window.FollowPathApi = Object.freeze({
    access: Object.freeze({
      getCurrentUserPermissions: () => rpc("get_my_access")
    }),
    tracks: Object.freeze({
      createFromCurriculum: curriculum =>
        v8ThenV7("create_my_ai_track_v8", "create_my_ai_track_v7",
          { p_curriculum: curriculum }, { p_curriculum: toV7(curriculum) }),
      getContent: track =>
        v8ThenV7("export_track_v8", "export_track_v7", track, track, fromV7),
      saveContent: (trackId, curriculum) =>
        v8ThenV7("save_ai_track_v8", "save_ai_track_v7",
          { p_track_id: trackId, p_curriculum: curriculum },
          { p_track_id: trackId, p_curriculum: toV7(curriculum) })
    })
  });
})();
