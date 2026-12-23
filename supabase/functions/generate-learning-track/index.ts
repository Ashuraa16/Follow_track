import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

const PROMPT_VERSION = "2.0.0";
const SYSTEM_PROMPT = `
You are Follow Track's autonomous, domain-independent learning architect.
Design the smallest complete, realistic, logically sequenced learning journey for the learner's goal.
AI decides the number and names of modules, topics, subtopics and activities. Never use a fixed template or fixed counts.
Support academic, professional, creative, language, practical, fitness-education, hobby and technical goals. Do not assume software development.
Use prerequisites, observable outcomes, appropriate active practice and realistic time estimates.
Add quizzes, projects, research, drills, reflections, simulations or other activity types only when they help the goal.
Do not add filler, arbitrary gamification, repeated content or unsupported resource URLs.
Prefer free/low-cost resources if budget is unspecified. Only include absolute HTTPS resource URLs you actually know; mark verification honestly.
For medical, legal, financial and safety domains, remain educational, avoid individualized professional advice and flag qualified supervision when needed.
If current level is uncertain, include a short diagnostic in assessmentPlan rather than blocking generation.
Return ONLY valid JSON. No markdown fences or prose.

Exact output contract:
{
 "format":"follow-track-curriculum",
 "schemaVersion":2,
 "promptVersion":"2.0.0",
 "track":{"name":"string","subtitle":"string","description":"string","domain":"string","goal":"string","desiredOutcome":"string","startingLevel":"string","assumptions":["string"],"estimatedDurationMinutes":0,"recommendedWeeklyMinutes":0,"successCriteria":["string"]},
 "modules":[{"id":"UUID","key":"stable-key","title":"string","summary":"string","position":0,"estimatedMinutes":0,"prerequisiteModuleKeys":[],"items":[{"id":"UUID","key":"stable-key","type":"lesson|concept|reading|video|exercise|drill|coding_task|research_task|project|quiz|reflection|simulation|field_practice|review|checkpoint|other","title":"string","description":"string","position":0,"estimatedMinutes":0,"required":true,"completionCriteria":["observable condition"],"content":{},"resources":[{"title":"string","url":"https://...","provider":"string","resourceType":"article|video|course|documentation|book|tool|other","access":"free|freemium|paid|unknown","verification":"verified|unverified","whyRelevant":"string"}],"dependsOnKeys":[]}]}],
 "globalResources":[],
 "assessmentPlan":{"diagnostic":null,"checkpoints":[],"finalEvidence":["string"]},
 "generationNotes":{"structureRationale":"string","coverageChecks":["string"],"limitations":["string"]}
}
Rules: non-empty goal/outcome/name and at least one module; counts are dynamic; UUIDs valid and IDs/keys unique; positions contiguous from zero; minutes are non-negative integers; required items have completion criteria; content is JSON data only; URLs must be HTTPS; dependencies must resolve and be acyclic; no secrets, HTML, executable code, rewards or XP.
Before returning, self-check completeness, prerequisite order, realism, domain fit, duplication, unique IDs/keys and valid JSON.
`.trim();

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
  if (!isRecord(value)) return ["Response must be a JSON object."];
  if (value.format !== "follow-track-curriculum" || value.schemaVersion !== 2) errors.push("Unsupported curriculum format or schema version.");
  if (!isRecord(value.track) || !String(value.track.name ?? "").trim() || !String(value.track.goal ?? "").trim() || !String(value.track.desiredOutcome ?? "").trim()) errors.push("Track name, goal and desired outcome are required.");
  if (!Array.isArray(value.modules) || value.modules.length < 1 || value.modules.length > 40) errors.push("Curriculum must contain between 1 and 40 modules.");
  const ids = new Set<string>();
  const keys = new Set<string>();
  const moduleKeys = new Set<string>();
  const graph = new Map<string, string[]>();
  const moduleItems = new Map<string, Array<{ key: string; required: boolean }>>();
  const allowedTypes = new Set(["lesson","concept","reading","video","exercise","drill","coding_task","research_task","project","quiz","reflection","simulation","field_practice","review","checkpoint","other"]);
  const modules = Array.isArray(value.modules) ? value.modules : [];
  for (const [mi, module] of modules.entries()) {
    if (!isRecord(module)) { errors.push(`Module ${mi + 1} must be an object.`); continue; }
    const moduleKey = String(module.key ?? "");
    if (!isUuid(module.id) || ids.has(String(module.id))) errors.push(`Module ${mi + 1} has an invalid or duplicate UUID.`);
    else ids.add(String(module.id));
    if (!moduleKey.trim() || keys.has(moduleKey)) errors.push(`Module ${mi + 1} has a missing or duplicate key.`);
    else { keys.add(moduleKey); moduleKeys.add(moduleKey); }
    if (module.position !== mi) errors.push(`Module ${mi + 1} has a non-contiguous position.`);
    if (!Number.isInteger(module.estimatedMinutes) || Number(module.estimatedMinutes) < 0) errors.push(`Module ${mi + 1} has invalid estimated minutes.`);
    if (module.prerequisiteModuleKeys !== undefined && !Array.isArray(module.prerequisiteModuleKeys)) errors.push(`Module ${mi + 1} prerequisiteModuleKeys must be an array.`);
    const prerequisites = Array.isArray(module.prerequisiteModuleKeys) ? module.prerequisiteModuleKeys.map(String) : [];
    graph.set(moduleKey, prerequisites);
    if (!Array.isArray(module.items) || module.items.length > 100) errors.push(`Module ${mi + 1} items must be an array (maximum 100).`);
    const children: Array<{ key: string; required: boolean }> = [];
    for (const [ii, item] of (Array.isArray(module.items) ? module.items : []).entries()) {
      if (!isRecord(item)) { errors.push(`Item ${mi + 1}.${ii + 1} must be an object.`); continue; }
      const itemKey = String(item.key ?? "");
      if (!isUuid(item.id) || ids.has(String(item.id))) errors.push(`Item ${mi + 1}.${ii + 1} has an invalid or duplicate UUID.`);
      else ids.add(String(item.id));
      if (!itemKey.trim() || keys.has(itemKey)) errors.push(`Item ${mi + 1}.${ii + 1} has a missing or duplicate key.`);
      else keys.add(itemKey);
      const dependencies = Array.isArray(item.dependsOnKeys) ? item.dependsOnKeys.map(String) : [];
      if (item.dependsOnKeys !== undefined && !Array.isArray(item.dependsOnKeys)) errors.push(`Item ${mi + 1}.${ii + 1} dependsOnKeys must be an array.`);
      graph.set(itemKey, dependencies);
      const required = item.required !== false;
      children.push({ key: itemKey, required });
      if (item.position !== ii) errors.push(`Item ${mi + 1}.${ii + 1} has a non-contiguous position.`);
      if (!allowedTypes.has(String(item.type))) errors.push(`Item ${mi + 1}.${ii + 1} has an unsupported type.`);
      if (!String(item.title ?? "").trim()) errors.push(`Item ${mi + 1}.${ii + 1} needs a title.`);
      if (!Number.isInteger(item.estimatedMinutes) || Number(item.estimatedMinutes) < 0) errors.push(`Item ${mi + 1}.${ii + 1} has invalid estimated minutes.`);
      if (required && (!Array.isArray(item.completionCriteria) || item.completionCriteria.length < 1)) errors.push(`Required item ${mi + 1}.${ii + 1} needs completion criteria.`);
      if (item.content !== undefined && !isRecord(item.content)) errors.push(`Item ${mi + 1}.${ii + 1} content must be an object.`);
      if (item.resources !== undefined && !Array.isArray(item.resources)) errors.push(`Item ${mi + 1}.${ii + 1} resources must be an array.`);
      for (const resource of (Array.isArray(item.resources) ? item.resources : [])) {
        if (!isRecord(resource) || typeof resource.url !== "string" || !/^https:\/\//i.test(resource.url)) errors.push(`Item ${mi + 1}.${ii + 1} contains a resource without an HTTPS URL.`);
      }
    }
    moduleItems.set(moduleKey, children);
    graph.set(moduleKey, [...prerequisites, ...children.filter(child => child.required).map(child => child.key)]);
  }
  for (const [mi, module] of modules.entries()) {
    if (!isRecord(module)) continue;
    const moduleKey = String(module.key ?? "");
    for (const dependency of (Array.isArray(module.prerequisiteModuleKeys) ? module.prerequisiteModuleKeys : []).map(String)) {
      if (!moduleKeys.has(dependency) || dependency === moduleKey) errors.push(`Module ${mi + 1} has an unresolved or self-referencing prerequisite.`);
    }
    for (const item of (Array.isArray(module.items) ? module.items : [])) {
      if (!isRecord(item)) continue;
      const itemKey = String(item.key ?? "");
      for (const dependency of (Array.isArray(item.dependsOnKeys) ? item.dependsOnKeys : []).map(String)) {
        if (!keys.has(dependency) || dependency === itemKey || dependency === moduleKey) errors.push(`Item "${itemKey}" has an unresolved, self-referencing or parent-module dependency.`);
      }
    }
  }
  const visiting = new Set<string>();
  const visited = new Set<string>();
  const visit = (key: string): boolean => {
    if (visiting.has(key)) return false;
    if (visited.has(key)) return true;
    visiting.add(key);
    for (const dependency of graph.get(key) ?? []) {
      if (graph.has(dependency) && !visit(dependency)) return false;
    }
    visiting.delete(key);
    visited.add(key);
    return true;
  };
  for (const key of graph.keys()) {
    if (!visit(key)) { errors.push("Curriculum prerequisites contain a cycle or a module depends on one of its own required activities."); break; }
  }
  return errors.slice(0, 30);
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
  const level = String(brief.currentLevel ?? "Not specified").trim().slice(0, 1500);
  const outcome = String(brief.desiredOutcome ?? "").trim().slice(0, 2000);
  if (!goal || !outcome) return json({ error: "A learning goal and desired outcome are required." }, 400);
  const learnerContext = {
    goal, currentLevel: level || "Not specified",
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
        { role: "system", content: SYSTEM_PROMPT },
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
