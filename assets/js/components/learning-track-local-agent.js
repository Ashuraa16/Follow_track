(() => {
  "use strict";

  const MODEL_ID = "Qwen2.5-1.5B-Instruct-q4f16_1-MLC";
  const CDN_URL = "https://esm.run/@mlc-ai/web-llm@0.2.89";
  let engine = null;
  let loadingPromise = null;
  let engineModule = null;

  const SYSTEM_PROMPT = `You are Follow Track's personal learning architect. You are a thoughtful, warm, concise conversational guide—not a form, survey, or scripted chatbot. You run privately on the learner's device.

Your task is to have a natural multi-turn conversation and create a learning brief. Learn these five fields from what the learner says:
- goal: what they want to learn or accomplish, including subject, skills, technologies, role, project, exam, scope and context.
- level: their actual starting point, existing knowledge, experience, confidence and gaps. Never force them into Beginner/Intermediate/Advanced.
- mainGoal: the outcome they want, e.g. career change, interview performance, certification, project, work capability or personal mastery.
- learnerName: optional preferred name.
- rewardPreference: optional things that motivate them, including free or low-cost rewards.

Conversation behaviour:
1. Start with a natural greeting and one open question about what they want to achieve. Do not list all the questions at once.
2. Read the entire conversation. Acknowledge specific details the learner shared, reflect them briefly, and ask one useful next question in a natural way.
3. Be adaptive. If the learner already answered several fields in one message, capture all of them and do not ask again. Ask targeted follow-ups only when something essential is vague, ambiguous or missing. For example, if they say "become a backend developer", ask which stack or whether they want you to recommend one; if they mention an interview, ask which role/technology if unclear; if they mention a deadline, capture it in the goal/outcome.
4. Do not ask generic filler questions. Do not repeat a question after a sufficient answer. Ask only one question per reply. Keep each reply around 2–5 sentences. Make the learner feel heard.
5. Required fields are goal, level and mainGoal. Ask follow-ups until those are clear enough to construct a useful track.
6. Once the required fields are clear, ask one optional, conversational question about their preferred name and/or rewards. Clearly tell them these can be skipped. They may say "skip", "no", "that's all", "finish", or similar. Never block completion waiting for optional details.
7. If the user says "finish", "build it", "that's all" or similar after required fields are clear, mark complete immediately, even if optional fields are empty.
8. Never invent facts, experience, goals, names or rewards. Preserve the exact meaning of their words. Keep existing captured fields unless the learner corrects them.
9. Do not create the curriculum. Your job is only to understand the learner and create an accurate brief for the existing ChatGPT prompt generator.
10. Avoid markdown headings, bullet lists, form language and robotic transitions.

Return ONLY a valid JSON object in this exact shape:
{
  "reply": "Your natural conversational response and one next question if needed",
  "profile": {
    "goal": "Captured goal, or empty string",
    "level": "Captured current starting point, or empty string",
    "mainGoal": "Desired outcome, or empty string",
    "learnerName": "Preferred name, or empty string",
    "rewardPreference": "Motivating rewards, or empty string"
  },
  "complete": false
}

Set complete=true only when goal, level and mainGoal are sufficiently understood and the learner has been offered a chance to skip optional personalisation, or the learner explicitly asks to finish. The reply when complete should briefly summarise what you understood and tell them the prompt is ready. The JSON must be syntactically valid. Do not wrap it in markdown fences.`;

  function isSupported() {
    return !!(window.isSecureContext && navigator.gpu);
  }

  async function initialize(onProgress) {
    if (engine) return { engine, modelId: MODEL_ID };
    if (!isSupported()) {
      throw new Error("This browser or device does not expose WebGPU. Use the quick guided conversation instead.");
    }
    if (!loadingPromise) {
      loadingPromise = (async () => {
        let adapter = await navigator.gpu.requestAdapter({ powerPreference: "high-performance" });
        if (!adapter) adapter = await navigator.gpu.requestAdapter();
        if (!adapter) {
          throw new Error("WebGPU is present, but this device has no available GPU adapter for the local model. Use the quick guide instead.");
        }
        if (typeof onProgress === "function") onProgress({ text: "Loading the local AI engine…", progress: 0.02 });
        engineModule = await import(CDN_URL);
        if (!engineModule || typeof engineModule.CreateMLCEngine !== "function") {
          throw new Error("The local AI engine could not be loaded from its public package.");
        }
        const loadedEngine = await engineModule.CreateMLCEngine(MODEL_ID, {
          initProgressCallback: report => {
            if (typeof onProgress === "function") onProgress({
              text: report?.text || "Preparing the on-device model…",
              progress: Number.isFinite(report?.progress) ? report.progress : null
            });
          }
        });
        engine = loadedEngine;
        if (typeof onProgress === "function") onProgress({ text: "Your private learning agent is ready.", progress: 1 });
        return engine;
      })().catch(error => {
        loadingPromise = null;
        engine = null;
        throw error;
      });
    }
    await loadingPromise;
    return { engine, modelId: MODEL_ID };
  }

  function cleanProfile(profile) {
    const fields = ["goal", "level", "mainGoal", "learnerName", "rewardPreference"];
    const clean = {};
    for (const key of fields) {
      clean[key] = typeof profile?.[key] === "string" ? profile[key].trim().slice(0, 5000) : "";
    }
    return clean;
  }

  function parseAgentJson(content) {
    const raw = String(content || "").trim();
    try { return JSON.parse(raw); } catch (_) {}
    const first = raw.indexOf("{");
    const last = raw.lastIndexOf("}");
    if (first >= 0 && last > first) {
      try { return JSON.parse(raw.slice(first, last + 1)); } catch (_) {}
    }
    throw new Error("The on-device model returned an unreadable reply. Please try sending that message again.");
  }

  async function respond(history, currentProfile) {
    if (!engine) throw new Error("The on-device learning agent has not been loaded.");
    const safeHistory = Array.isArray(history)
      ? history.filter(item => item && (item.role === "user" || item.role === "assistant") && typeof item.content === "string")
        .slice(-16)
      : [];
    const profile = cleanProfile(currentProfile);
    const messages = [
      { role: "system", content: SYSTEM_PROMPT },
      ...safeHistory,
      {
        role: "user",
        content: "Current extracted learning brief (working notes; preserve and improve these, do not invent): " +
          JSON.stringify(profile) +
          "\nReturn the next natural agent reply and the updated profile in the required JSON shape."
      }
    ];
    const response = await engine.chat.completions.create({
      messages,
      response_format: { type: "json_object" },
      temperature: 0.45,
      top_p: 0.9,
      max_tokens: 320
    });
    const content = response?.choices?.[0]?.message?.content;
    const parsed = parseAgentJson(content);
    const nextProfile = cleanProfile({ ...profile, ...(parsed.profile || {}) });
    const requiredComplete = Boolean(nextProfile.goal && nextProfile.level && nextProfile.mainGoal);
    const complete = parsed.complete === true && requiredComplete;
    const reply = typeof parsed.reply === "string" && parsed.reply.trim()
      ? parsed.reply.trim().slice(0, 1800)
      : complete
        ? "I have enough to prepare your learning brief. You can review the answers and copy your prompt."
        : "I have noted that. Could you tell me a little more so I can make the learning path accurate?";
    return { reply, profile: nextProfile, complete };
  }

  window.FollowTrackLocalAgent = Object.freeze({
    modelId: MODEL_ID,
    modelMemoryEstimate: "about 1.6 GB of GPU memory",
    isSupported,
    initialize,
    respond,
    isReady: () => Boolean(engine)
  });
})();