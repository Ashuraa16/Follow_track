const { test, expect } = require("@playwright/test");
const fs = require("node:fs");
const path = require("node:path");

const root = path.join(__dirname, "../..");
const prompt = fs.readFileSync(path.join(root, "supabase/functions/generate-learning-track/curriculum-prompt.ts"), "utf8");
const edge = fs.readFileSync(path.join(root, "supabase/functions/generate-learning-track/index.ts"), "utf8");
const schema = JSON.parse(fs.readFileSync(path.join(root, "docs/follow-track-curriculum-v3.schema.json"), "utf8"));
const migration = fs.readFileSync(path.join(root, "supabase/migrations/20261223210000_hierarchical_curriculum_v3.sql"), "utf8");
const validatorFix = fs.readFileSync(path.join(root, "supabase/migrations/20261223130258_hierarchical_curriculum_v3_validator_alias_fix.sql"), "utf8");
const dashboard = fs.readFileSync(path.join(root, "pages/app/dashboard.html"), "utf8");

test("canonical prompt and Edge Function use the same v3 contract", async () => {
  expect(prompt).toContain('PROMPT_VERSION = "3.0.0"');
  expect(prompt).toContain("TRACK → MODULES → SECTIONS → TOPICS");
  expect(prompt).toContain("schemaVersion");
  expect(prompt).toContain("This generation service does not browse the live web");
  expect(edge).toContain('import { CURRICULUM_SYSTEM_PROMPT, PROMPT_VERSION } from "./curriculum-prompt.ts"');
  expect(edge).toContain("content: CURRICULUM_SYSTEM_PROMPT");
  expect(edge).toContain("value.schemaVersion !== 3");
});

test("database dependency-cycle validator uses unambiguous SQL aliases", async () => {
  expect(validatorFix).toContain("as module_rows(module_json)");
  expect(validatorFix).toContain("as section_rows(section_json)");
  expect(validatorFix).toContain("as topic_rows(topic_json)");
  expect(validatorFix).not.toContain("from jsonb_array_elements(p_curriculum->'modules') m");
});

test("JSON schema enforces modules, sections and topics", async () => {
  expect(schema.properties.schemaVersion.const).toBe(3);
  expect(schema.$defs.module.required).toContain("sections");
  expect(schema.$defs.module.properties.sections.minItems).toBe(1);
  expect(schema.$defs.section.required).toContain("topics");
  expect(schema.$defs.section.properties.topics.minItems).toBe(1);
  expect(schema.$defs.topic.required).toContain("completionCriteria");
  expect(schema.$defs.topic.properties.type.enum).toContain("coding_task");
});


test("database contract validates nested exam links and preserves curriculum metadata on import", async () => {
  expect(migration).toContain("p_curriculum#>'{track,examTargets}'");
  expect(migration).toContain("p_curriculum->>'format' is distinct from 'follow-track-curriculum'");
  expect(migration).toContain("coalesce(v_source.curriculum_metadata,'{}'::jsonb)");
  expect(migration).toContain("jsonb_set(coalesce(v_source.curriculum_metadata");
  expect(migration).toContain("create or replace function public.create_ai_track_v3");
  expect(migration).toContain("create or replace function public.save_ai_track_v3");
  expect(migration).toContain("create or replace function public.import_track_from_share");
  expect(migration).toContain("create or replace function public.admin_get_ai_track_v3");
  expect(migration).toContain("v_module_keys text[]");
  expect(migration).toContain("v_has_cycle boolean");
  expect(migration).toContain("follow_track.share_import.");
  expect(migration).toContain("import_key");
  expect(migration).not.toMatch(/^\$;$/m);
  expect(migration).toContain("create or replace function public.list_my_ai_submissions");
  expect(migration).toContain("create or replace function public.get_my_ai_submission_v3");
  expect(migration).toContain("create or replace function public.resubmit_ai_track_v3");
  expect(migration).toContain("create or replace function public.delete_my_ai_submission");
  expect(dashboard).toContain('functions.invoke(\n          "generate-learning-track"');
  expect(dashboard).toContain('rpc(\n          "create_ai_track_v3"');
  expect(dashboard).toContain("list_my_ai_submissions");
  expect(dashboard).toContain("Edit and resubmit");
  expect(dashboard).toContain("generation-error");
  expect(schema.$defs.track.properties.examTargets).toBeDefined();
});
