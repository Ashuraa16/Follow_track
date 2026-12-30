import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { CURRICULUM_SYSTEM_PROMPT, PROMPT_VERSION } from "./curriculum-prompt.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
});

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}
function isUuid(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}
function validateCurriculum(value: unknown): string[] {
  const errors: string[] = [];
  const validMinutes = (n: unknown) => Number.isInteger(n) && Number(n) >= 0;
  if (!isRecord(value)) return ["Response must be a JSON object."];
  if (value.format !== "follow-track-curriculum" || value.schemaVersion !== 3 || value.promptVersion !== PROMPT_VERSION) {
    errors.push("Unsupported curriculum format, schema version or prompt version.");
  }
  if (!isRecord(value.track) || !String(value.track.name ?? "").trim() || !String(value.track.goal ?? "").trim() || !String(value.track.desiredOutcome ?? "").trim()) {
    errors.push("Track name, goal and desired outcome are required.");
  } else {
    const t = value.track;
    for (const field of ["subtitle","description","domain","startingLevel"]) {
      if (typeof t[field] !== "string") errors.push("Track " + field + " must be a string.");
    }
    if (!Array.isArray(t.assumptions) || !Array.isArray(t.successCriteria) || !Array.isArray(t.examTargets)) errors.push("Track assumptions, success criteria and exam targets must be arrays.");
    if (!validMinutes(t.estimatedDurationMinutes) || !validMinutes(t.recommendedWeeklyMinutes)) errors.push("Track duration estimates must be non-negative integers.");
  }
  if (!Array.isArray(value.globalResources)) errors.push("globalResources must be an array.");
  for (const resource of (Array.isArray(value.globalResources) ? value.globalResources : [])) {
    if (!isRecord(resource) || !String(resource.title ?? "").trim() || !String(resource.provider ?? "").trim() ||
        typeof resource.url !== "string" || !/^https:\/\//i.test(resource.url) ||
        !String(resource.whyRelevant ?? "").trim() ||
        !["article","video","course","documentation","book","tool","official_exam","sample_paper","other"].includes(String(resource.resourceType)) ||
        !["free","freemium","paid","unknown"].includes(String(resource.access)) ||
        !["verified","unverified"].includes(String(resource.verification))) {
      errors.push("A global resource is incomplete or has an invalid HTTPS URL.");
    }
  }
  if (!isRecord(value.assessmentPlan) || !("diagnostic" in value.assessmentPlan) || !Array.isArray(value.assessmentPlan.checkpoints) || !Array.isArray(value.assessmentPlan.finalEvidence)) {
    errors.push("assessmentPlan must include checkpoints and finalEvidence arrays.");
  }
  if (!isRecord(value.generationNotes) || typeof value.generationNotes.structureRationale !== "string" || !Array.isArray(value.generationNotes.coverageChecks) || !Array.isArray(value.generationNotes.limitations)) {
    errors.push("generationNotes must include coverageChecks and limitations arrays.");
  }
  const modules = Array.isArray(value.modules) ? value.modules : [];
  if (!modules.length || modules.length > 40) errors.push("Curriculum must contain between 1 and 40 modules.");
  const ids = new Set<string>();
  const keys = new Set<string>();
  const moduleKeys = new Set<string>();
  const sectionKeys = new Set<string>();
  const topicKeys = new Set<string>();
  const graph = new Map<string, string[]>();
  const sequenceRanks = new Map<string, number>();
  let totalSections = 0, totalTopics = 0;
  const types = new Set(["topic","subtopic","lesson","concept","challenge","interview_question","question","exercise","drill","coding_task","project","simulation","research_task","checkpoint","reflection","practical_task","reading","video","quiz","field_practice","review","other"]);
  const addIdentity = (node: Record<string, unknown>, label: string) => {
    const id = node.id, key = String(node.key ?? "");
    if (!isUuid(id) || ids.has(String(id))) errors.push(label + " has an invalid or duplicate UUID.");
    else ids.add(String(id));
    if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(key) || keys.has(key)) errors.push(label + " has an invalid, missing or duplicate semantic key.");
    else keys.add(key);
    return key;
  };
  for (const [mi, rawModule] of modules.entries()) {
    if (!isRecord(rawModule)) { errors.push("Module " + (mi + 1) + " must be an object."); continue; }
    const mk = addIdentity(rawModule, "Module " + (mi + 1));
    moduleKeys.add(mk);
    sequenceRanks.set(mk, mi * 1_000_000_000_000);
    if (!String(rawModule.title ?? "").trim() || typeof rawModule.summary !== "string") errors.push("Module " + (mi + 1) + " needs a title and summary.");
    if (rawModule.position !== mi) errors.push("Module " + (mi + 1) + " has a non-contiguous position.");
    if (!validMinutes(rawModule.estimatedMinutes)) errors.push("Module " + (mi + 1) + " has invalid estimated minutes.");
    const moduleDeps = Array.isArray(rawModule.prerequisiteModuleKeys) ? rawModule.prerequisiteModuleKeys.map(String) : [];
    if (!Array.isArray(rawModule.prerequisiteModuleKeys)) errors.push("Module prerequisites must be an array.");
    graph.set(mk, moduleDeps);
    const sections = Array.isArray(rawModule.sections) ? rawModule.sections : [];
    if (sections.length !== 1 || String(sections[0]?.title ?? "").trim().toLowerCase() !== "main section") errors.push("Module " + (mi + 1) + " must contain exactly one Main Section.");
    if (!Array.isArray(rawModule.learningSections)) errors.push("Module " + (mi + 1) + " must include learningSections (an array, possibly empty).");
    for (const [si, rawSection] of sections.entries()) {
      totalSections++;
      if (totalSections > 600) errors.push("Curriculum contains too many sections.");
      if (!isRecord(rawSection)) { errors.push("Section " + (mi + 1) + "." + (si + 1) + " must be an object."); continue; }
      const sk = addIdentity(rawSection, "Section " + (mi + 1) + "." + (si + 1));
      sectionKeys.add(sk);
      sequenceRanks.set(sk, mi * 1_000_000_000_000 + si * 1_000_000);
      if (!String(rawSection.title ?? "").trim() || typeof rawSection.summary !== "string") errors.push("Section " + (mi + 1) + "." + (si + 1) + " needs a title and summary.");
      if (rawSection.position !== si) errors.push("Section " + (mi + 1) + "." + (si + 1) + " has a non-contiguous position.");
      if (!validMinutes(rawSection.estimatedMinutes)) errors.push("Section " + (mi + 1) + "." + (si + 1) + " has invalid estimated minutes.");
      const sectionDeps = Array.isArray(rawSection.prerequisiteSectionKeys) ? rawSection.prerequisiteSectionKeys.map(String) : [];
      if (!Array.isArray(rawSection.prerequisiteSectionKeys)) errors.push("Section prerequisites must be an array.");
      graph.set(sk, [...sectionDeps, mk]);
      const topics = Array.isArray(rawSection.topics) ? rawSection.topics : [];
      if (!topics.length || topics.length > 100) errors.push("Section " + (mi + 1) + "." + (si + 1) + " must contain 1 to 100 topics.");
      for (const [ti, rawTopic] of topics.entries()) {
        totalTopics++;
        if (totalTopics > 2000) errors.push("Curriculum contains too many topics.");
        if (!isRecord(rawTopic)) { errors.push("Topic " + (mi + 1) + "." + (si + 1) + "." + (ti + 1) + " must be an object."); continue; }
        const tk = addIdentity(rawTopic, "Topic " + (mi + 1) + "." + (si + 1) + "." + (ti + 1));
        topicKeys.add(tk);
        sequenceRanks.set(tk, mi * 1_000_000_000_000 + si * 1_000_000 + ti);
        if (!String(rawTopic.title ?? "").trim() || typeof rawTopic.description !== "string") errors.push("Topic " + tk + " needs a title and description.");
        if (rawTopic.position !== ti) errors.push("Topic " + tk + " has a non-contiguous position.");
        if (!types.has(String(rawTopic.type))) errors.push("Topic " + tk + " has an unsupported type.");
        if (!validMinutes(rawTopic.estimatedMinutes)) errors.push("Topic " + tk + " has invalid estimated minutes.");
        if (typeof rawTopic.required !== "boolean") errors.push("Topic " + tk + " required flag must be boolean.");
        if (!Array.isArray(rawTopic.completionCriteria) || (rawTopic.required !== false && !rawTopic.completionCriteria.length)) errors.push("Required topic " + tk + " needs completion criteria.");
        if (!isRecord(rawTopic.content)) errors.push("Topic " + tk + " content must be an object.");
        if (!Array.isArray(rawTopic.resources)) errors.push("Topic " + tk + " resources must be an array.");
        for (const resource of (Array.isArray(rawTopic.resources) ? rawTopic.resources : [])) {
          if (!isRecord(resource) || !String(resource.title ?? "").trim() || !String(resource.provider ?? "").trim() ||
              typeof resource.url !== "string" || !/^https:\/\//i.test(resource.url) || !String(resource.whyRelevant ?? "").trim() ||
              !["article","video","course","documentation","book","tool","official_exam","sample_paper","other"].includes(String(resource.resourceType)) ||
              !["free","freemium","paid","unknown"].includes(String(resource.access)) ||
              !["verified","unverified"].includes(String(resource.verification))) errors.push("Topic " + tk + " contains an incomplete resource or invalid HTTPS URL.");
        }
        const deps = Array.isArray(rawTopic.dependsOnKeys) ? rawTopic.dependsOnKeys.map(String) : [];
        if (!Array.isArray(rawTopic.dependsOnKeys)) errors.push("Topic dependencies must be an array.");
        graph.set(tk, [...deps, sk]);
      }
    }
    const localActivityKeys = new Set(
      (Array.isArray(sections[0]?.topics) ? sections[0].topics : [])
        .filter(isRecord).map(topic => String(topic.key ?? ""))
    );
    const learningSections = Array.isArray(rawModule.learningSections) ? rawModule.learningSections : [];
    if (learningSections.length > 40) errors.push("Module " + (mi + 1) + " contains too many learning sections.");
    for (const [li, rawLearningSection] of learningSections.entries()) {
      if (!isRecord(rawLearningSection)) { errors.push("Learning Section " + (mi + 1) + "." + (li + 1) + " must be an object."); continue; }
      const sectionKey = addIdentity(rawLearningSection, "Learning Section " + (mi + 1) + "." + (li + 1));
      if (!String(rawLearningSection.title ?? "").trim() || typeof rawLearningSection.summary !== "string") errors.push("Learning Section " + sectionKey + " needs a title and summary.");
      if (rawLearningSection.position !== li) errors.push("Learning Section " + sectionKey + " has a non-contiguous position.");
      if (!validMinutes(rawLearningSection.estimatedMinutes)) errors.push("Learning Section " + sectionKey + " has invalid estimated minutes.");
      if (!Array.isArray(rawLearningSection.activityKeys) || !rawLearningSection.activityKeys.length) errors.push("Learning Section " + sectionKey + " must reference at least one Main Section activity.");
      const seenRefs = new Set<string>();
      for (const rawKey of (Array.isArray(rawLearningSection.activityKeys) ? rawLearningSection.activityKeys : [])) {
        const activityKey = String(rawKey);
        if (!localActivityKeys.has(activityKey)) errors.push("Learning Section " + sectionKey + " references an activity outside this module.");
        if (seenRefs.has(activityKey)) errors.push("Learning Section " + sectionKey + " repeats activity " + activityKey + ".");
        seenRefs.add(activityKey);
      }
      if ("activities" in rawLearningSection || "topics" in rawLearningSection || "progress" in rawLearningSection) {
        errors.push("Learning Section " + sectionKey + " must contain references only, not duplicated content or progress.");
      }
    }
  }
  for (const [mi, rawModule] of modules.entries()) {
    if (!isRecord(rawModule)) continue;
    for (const dep of (Array.isArray(rawModule.prerequisiteModuleKeys) ? rawModule.prerequisiteModuleKeys : []).map(String)) {
      if (!moduleKeys.has(dep)) errors.push("Module " + (mi + 1) + " has an unresolved module prerequisite.");
    }
    for (const rawSection of (Array.isArray(rawModule.sections) ? rawModule.sections : [])) {
      if (!isRecord(rawSection)) continue;
      for (const dep of (Array.isArray(rawSection.prerequisiteSectionKeys) ? rawSection.prerequisiteSectionKeys : []).map(String)) {
        if (!sectionKeys.has(dep)) errors.push("Section has an unresolved section prerequisite.");
      }
      for (const rawTopic of (Array.isArray(rawSection.topics) ? rawSection.topics : [])) {
        if (!isRecord(rawTopic)) continue;
        for (const dep of (Array.isArray(rawTopic.dependsOnKeys) ? rawTopic.dependsOnKeys : []).map(String)) {
          if (!keys.has(dep)) errors.push("Topic has an unresolved dependency: " + dep);
        }
      }
    }
  }
  for (const [sourceKey, dependencies] of graph.entries()) {
    const sourceRank = sequenceRanks.get(sourceKey);
    for (const dependencyKey of dependencies) {
      const dependencyRank = sequenceRanks.get(dependencyKey);
      if (sourceRank !== undefined && dependencyRank !== undefined && dependencyRank >= sourceRank) {
        errors.push("Curriculum dependency " + dependencyKey + " must appear before " + sourceKey + ".");
      }
    }
  }
  const visiting = new Set<string>(), visited = new Set<string>();
  const visit = (key: string): boolean => {
    if (visiting.has(key)) return false;
    if (visited.has(key)) return true;
    visiting.add(key);
    for (const dep of graph.get(key) ?? []) if (graph.has(dep) && !visit(dep)) return false;
    visiting.delete(key); visited.add(key); return true;
  };
  for (const key of graph.keys()) if (!visit(key)) { errors.push("Curriculum dependencies contain a cycle."); break; }
  if (value.track && isRecord(value.track)) {
    if (!Array.isArray(value.track.examTargets)) errors.push("track.examTargets must be an array.");
    for (const exam of (Array.isArray(value.track.examTargets) ? value.track.examTargets : [])) {
      if (!isRecord(exam) || !String(exam.name ?? "").trim() || !String(exam.jurisdictionOrBody ?? "").trim() || typeof exam.notes !== "string" || !("officialUrl" in exam) ||
          (exam.officialUrl != null && (typeof exam.officialUrl !== "string" || !/^https:\/\//i.test(exam.officialUrl))) ||
          !["verified","unverified"].includes(String(exam.verification))) {
        errors.push("Exam targets need a name, honest verification status and an HTTPS URL or null.");
      }
    }
  }
  return errors.slice(0, 40);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const providerKey = Deno.env.get("OPENAI_API_KEY");
  const model = Deno.env.get("AI_MODEL") ?? "gpt-4.1-mini";
  if (!supabaseUrl || !anonKey) return json({ error: "Supabase function configuration is incomplete." }, 500);
  if (!providerKey) return json({ error: "AI generation is not configured yet. The server-side AI provider key is missing." }, 503);

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return json({ error: "Sign in to generate a track." }, 401);
  const token = authorization.slice(7);
  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await supabase.auth.getUser(token);
  if (authError || !authData.user) return json({ error: "Your session is invalid or has expired. Sign in again." }, 401);

  const { data: profile, error: profileError } = await supabase
    .from("profiles").select("id,is_active").eq("id", authData.user.id).maybeSingle();
  if (profileError) return json({ error: "Could not verify account access." }, 500);
  if (!profile || profile.is_active !== true) return json({ error: "Your account is not approved for track generation." }, 403);

  let body: unknown;
  try { body = await req.json(); } catch { return json({ error: "Request body must be valid JSON." }, 400); }
  if (!isRecord(body)) return json({ error: "Invalid request body." }, 400);
  const brief = isRecord(body.brief) ? body.brief : {};
  const goal = String(brief.goal ?? "").trim().slice(0, 3000);
  const goalCategory = String(brief.goalCategory ?? "").trim().slice(0, 300);
  const level = String(brief.currentLevel ?? "Not specified").trim().slice(0, 1500);
  const outcome = String(brief.desiredOutcome ?? "").trim().slice(0, 2000);
  if (!goal || !outcome) return json({ error: "A learning goal and desired outcome are required." }, 400);
  const learnerContext = {
    goal, goalCategory, currentLevel: level || "Not specified",
    desiredOutcome: outcome,
    timeline: String(brief.timeline ?? "Flexible").slice(0, 500),
    availableTime: String(brief.availableTime ?? "Not specified").slice(0, 500),
    preferences: String(brief.preferences ?? "Prefer practical, accessible and low-cost learning").slice(0, 2000),
    locale: String(brief.locale ?? "en").slice(0, 20),
  };

  const upstream = await fetch("https://api.openai.com/v1/chat/completions", {
    method: "POST",
    headers: { "Authorization": `Bearer ${providerKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      model,
      temperature: 0.35,
      response_format: { type: "json_object" },
      messages: [
        { role: "system", content: CURRICULUM_SYSTEM_PROMPT },
        { role: "user", content: JSON.stringify(learnerContext) },
      ],
    }),
    signal: AbortSignal.timeout(90000),
  }).catch(() => null);
  if (!upstream) return json({ error: "The AI provider could not be reached. Try again shortly." }, 502);
  if (!upstream.ok) {
    const status = upstream.status;
    return json({ error: status === 429 ? "AI generation is busy. Wait briefly and try again." : "The AI provider rejected the generation request.", providerStatus: status }, status === 429 ? 429 : 502);
  }
  const result = await upstream.json().catch(() => null);
  const content = result?.choices?.[0]?.message?.content;
  if (typeof content !== "string") return json({ error: "The AI provider returned an empty response." }, 502);
  let curriculum: unknown;
  try { curriculum = JSON.parse(content); } catch { return json({ error: "The AI returned invalid JSON. Please retry generation." }, 502); }
  const validationErrors = validateCurriculum(curriculum);
  if (validationErrors.length) return json({ error: "The generated curriculum did not pass validation. Please retry.", validationErrors }, 422);

  return json({
    curriculum,
    meta: { promptVersion: PROMPT_VERSION, model, generatedAt: new Date().toISOString(), validated: true },
  });
});
