const { test, expect } = require("@playwright/test");
const fs = require("node:fs");
const path = require("node:path");

const root = path.join(__dirname, "../..");
const prompt = fs.readFileSync(path.join(root, "supabase/functions/generate-learning-track/curriculum-prompt.ts"), "utf8");
const edge = fs.readFileSync(path.join(root, "supabase/functions/generate-learning-track/index.ts"), "utf8");
const schema = JSON.parse(fs.readFileSync(path.join(root, "docs/follow-track-curriculum-v3.schema.json"), "utf8"));

test("canonical prompt and Edge Function use the same v3 contract", async () => {
  expect(prompt).toContain('PROMPT_VERSION = "3.0.0"');
  expect(prompt).toContain("TRACK → MODULES → SECTIONS → TOPICS");
  expect(prompt).toContain('"schemaVersion": 3');
  expect(edge).toContain('import { CURRICULUM_SYSTEM_PROMPT, PROMPT_VERSION } from "./curriculum-prompt.ts"');
  expect(edge).toContain("content: CURRICULUM_SYSTEM_PROMPT");
  expect(edge).toContain("value.schemaVersion !== 3");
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
