(() => {
  "use strict";

  const client = window.FollowTrackSupabase?.client;
  const STOP_WORDS = new Set([
    "a","an","and","are","as","at","be","become","by","can","do","for","from","get",
    "how","i","in","into","is","it","me","my","of","on","or","the","to","want",
    "what","with","you","your","learn","learning","study","studying","good","best",
    "beginner","intermediate","advanced","level","course","track","roadmap"
  ]);

  const SYNONYMS = {
    python: ["python", "django", "flask", "fastapi", "pandas"],
    backend: ["backend", "api", "apis", "server", "servers", "rest", "database"],
    ai: ["ai", "artificial", "intelligence", "machine", "learning", "llm", "llms"],
    developer: ["developer", "development", "engineer", "engineering"],
    frontend: ["frontend", "front-end", "ui", "web", "react", "angular"],
    java: ["java", "spring", "springboot", "spring-boot"],
    data: ["data", "analytics", "analysis", "sql", "visualization"],
    cloud: ["cloud", "aws", "azure", "gcp", "deployment", "deploy"],
    mobile: ["mobile", "android", "ios", "flutter", "kotlin"],
    interview: ["interview", "job", "hiring", "technical", "coding", "dsa", "data structures", "algorithms", "system design"],
    exam: ["exam", "certification", "assessment", "test", "syllabus", "mock test", "practice questions"],
    python: ["python", "django", "flask", "fastapi", "pandas", "backend", "api"],
    backend: ["backend", "api", "apis", "server", "servers", "rest", "database", "python", "java", "node"]
  };

  function tokens(value) {
    return String(value || "")
      .toLocaleLowerCase()
      .replace(/[^a-z0-9+#.\s-]/g, " ")
      .split(/\s+/)
      .map(word => word.trim())
      .filter(word => word.length > 1 && !STOP_WORDS.has(word));
  }

  function expand(words) {
    const result = new Set(words);
    words.forEach(word => {
      Object.entries(SYNONYMS).forEach(([key, values]) => {
        if (word === key || values.includes(word)) {
          values.forEach(value => result.add(value));
          result.add(key);
        }
      });
    });
    return result;
  }

  function rankTrack(track, profile) {
    const goalWords = expand(tokens([
      profile?.goal,
      profile?.mainGoal
    ].join(" ")));
    const levelWords = new Set(tokens(profile?.level));
    const name = String(track.name || "").toLocaleLowerCase();
    const subtitle = String(track.subtitle || "").toLocaleLowerCase();
    const description = String(track.description || "").toLocaleLowerCase();
    const curriculum = String(track.catalogue_text || "").toLocaleLowerCase();
    const catalogueText = `${name} ${subtitle} ${description} ${curriculum}`;
    let score = 0;
    const matched = [];

    goalWords.forEach(word => {
      let weight = 0;
      if (name.includes(word)) weight += 4;
      if (subtitle.includes(word)) weight += 2;
      if (description.includes(word)) weight += 1;
      if (curriculum.includes(word)) weight += 1;
      if (weight > 0) {
        score += weight;
        matched.push(word);
      }
    });

    // Reward specific phrase overlap, while not ranking on "beginner" or "course".
    const compactGoal = String(profile?.goal || "").toLocaleLowerCase().trim();
    if (compactGoal.length >= 5 && catalogueText.includes(compactGoal)) score += 8;
    if (/interview|job|placement|hiring/i.test(compactGoal) && /interview|career|job|placement|hiring|dsa|system design/i.test(catalogueText)) score += 5;
    if (/exam|certification|test|competitive/i.test(compactGoal) && /exam|certification|test|assessment|practice|mock/i.test(catalogueText)) score += 5;
    if (levelWords.has("beginner") && /beginner|foundation|from scratch/i.test(catalogueText)) score += 1;

    return { ...track, score, matched_terms: [...new Set(matched)].slice(0, 6) };
  }

  async function recommend(profile, limit = 6) {
    if (!client) throw new Error("The track catalogue is unavailable. Refresh the page and try again.");
    const { data, error } = await client
      .from("learning_tracks")
      .select("id,name,subtitle,description,source,created_at")
      .eq("visibility", "public")
      .is("archived_at", null)
      .order("created_at", { ascending: false })
      .limit(250);
    if (error) throw error;

    const tracks = data || [];
    const ids = tracks.map(track => track.id).filter(Boolean);
    const curriculumByTrack = new Map();
    if (ids.length) {
      // Search the published curriculum as well as the track title/description.
      // If a deployment has stricter read policies on curriculum tables, the
      // public metadata search remains available as a safe fallback.
      const [modulesResult, topicsResult] = await Promise.all([
        client.from("track_modules").select("track_id,title").in("track_id", ids),
        client.from("track_topics").select("track_id,title").in("track_id", ids)
      ]);
      if (!modulesResult.error) {
        (modulesResult.data || []).forEach(row => {
          curriculumByTrack.set(row.track_id, [curriculumByTrack.get(row.track_id) || "", row.title || ""].join(" "));
        });
      }
      if (!topicsResult.error) {
        (topicsResult.data || []).forEach(row => {
          curriculumByTrack.set(row.track_id, [curriculumByTrack.get(row.track_id) || "", row.title || ""].join(" "));
        });
      }
    }

    return tracks
      .map(track => rankTrack({ ...track, catalogue_text: curriculumByTrack.get(track.id) || "" }, profile || {}))
      .filter(track => track.score >= 3)
      .sort((a, b) => b.score - a.score)
      .slice(0, Math.max(1, Math.min(Number(limit) || 6, 10)));
  }

  async function enroll(trackId) {
    if (!client) throw new Error("The track catalogue is unavailable. Refresh the page and try again.");
    if (!trackId) throw new Error("Choose a track first.");
    const { data, error } = await client.rpc("enroll_public_track", {
      p_track: trackId
    });
    if (error) throw error;
    return data || trackId;
  }

  window.FollowTrackCatalogue = Object.freeze({ recommend, enroll });
})();