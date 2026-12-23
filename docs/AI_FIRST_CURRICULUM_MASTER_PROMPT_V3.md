# Follow Track — Curriculum Master Prompt v3

**Version:** 3.0.0  
**Schema:** `follow-track-curriculum` / `schemaVersion: 3`

The canonical prompt used by the Edge Function lives in `supabase/functions/generate-learning-track/curriculum-prompt.ts`. That file is the source of truth and is imported directly by the Edge Function. Do not maintain a second editable copy in a runtime file.

## Required hierarchy

`Track → Modules → Sections → Topics`

- Modules represent major phases or capabilities.
- Sections group coherent, independently inspectable learning units.
- Topics are learner-facing activities: lessons, concepts, practice, coding tasks, projects, exam drills, research, quizzes, reflections, simulations and other domain-appropriate work.
- Every module contains sections; every section contains topics.
- The first recommended sequence is coherent. Learners can inspect any section without being forced to complete earlier sections first.

## Generation principles

The AI decides the number of modules, sections and topics based on the goal, starting level, outcome, time and domain. It does not use fixed templates or arbitrary counts. Exam and certification goals include official links only when identifiable; unknown URLs are never fabricated. The generation service does not browse the live web, so resources and exam links must be marked unverified unless their exact URL and current validity were supplied by trusted context. Never mark a plausible-looking URL as verified. High-stakes subjects remain educational and must not imply professional advice or qualification.

## Output and validation

The final curriculum is JSON only. The machine-readable contract is `docs/follow-track-curriculum-v3.schema.json`. The Edge Function validates hierarchy, UUIDs, unique semantic keys, sibling order, supported topic types, measurable completion criteria, HTTPS resources and dependency integrity before returning the JSON.

## Version discipline

Any hierarchy or output-contract change must update the canonical prompt, JSON Schema, Edge Function validator, persistence RPC, learner runtime, progress-share contract, import path and automated tests together. Do not deploy a prompt-only change against an older database or renderer.
