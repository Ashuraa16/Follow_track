const { test, expect } = require("@playwright/test");
const path = require("node:path");

async function mountRuntime(page, { items, progress = [], failProgressSave = false, schemaVersion = 2, curriculumMetadata = {} } = {}) {
  await page.goto("/");
  await page.setContent(`
    <main>
      <h1 id="welcomeHeading"></h1>
      <p id="welcomeDescription"></p>
      <div id="trackHomePage"></div>
      <div class="shell"><nav>
        <button data-view="modules">Journey</button>
        <button data-view="topics">Topics</button>
        <button data-view="coding">Practice</button>
        <button data-view="workspace">Challenges</button>
        <button data-view="todo">In progress</button>
        <button data-view="completed">Completed</button>
        <button data-view="review">Review</button>
      </nav></div>
      <div id="moduleList"></div><footer class="footer"></footer>
      <button data-open-quest="track-1">Open track</button>
    </main>`);
  await page.evaluate(({ items, progress, failProgressSave, schemaVersion, curriculumMetadata }) => {
    const track = { id: "track-1", name: "AI Learning Track", description: "Dynamic curriculum", schema_version: schemaVersion, curriculum_metadata: curriculumMetadata };
    const client = {
      auth: { getUser: async () => ({ data: { user: { id: "user-1" } } }) },
      from(table) {
        const query = { filters: {}, selected: "" };
        query.select = value => { query.selected = value; return query; };
        query.eq = (key, value) => { query.filters[key] = value; return query; };
        query.in = (key, value) => { query.filters[key] = value; return query; };
        query.order = () => Promise.resolve({ data: items, error: null });
        query.single = async () => table === "learning_tracks"
          ? { data: track, error: null }
          : { data: null, error: null };
        query.maybeSingle = async () => ({ data: { schema_version: 2 }, error: null });
        query.upsert = payload => {
          query.payload = payload;
          return query;
        };
        query.then = undefined;
        query.selectAfterWrite = undefined;
        if (table === "track_item_progress") {
          query.in = async () => ({ data: progress, error: null });
          query.select = value => {
            if (query.payload) return query;
            query.selected = value;
            return query;
          };
          query.single = async () => failProgressSave
            ? { data: null, error: { message: "Simulated progress save failure" } }
            : { data: { ...query.payload, id: "progress-1" }, error: null };
        }
        return query;
      }
    };
    window.FollowTrackSupabase = { client };
  }, { items, progress, failProgressSave, schemaVersion, curriculumMetadata });
  page.on("pageerror", error => console.log("[runtime pageerror]", error.stack || error.message));
  page.on("console", message => { if (message.type() === "error") console.log("[runtime console]", message.text()); });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-first-track-runtime.js") });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-curriculum-editor.js") });
  const initialized = await page.evaluate(() => ({
    hasClient: Boolean(window.FollowTrackSupabase?.client),
    hasRoot: Boolean(document.getElementById("moduleList")),
    hasRuntime: Boolean(window.FollowTrackV2Runtime)
  }));
  if (!initialized.hasClient || !initialized.hasRoot || !initialized.hasRuntime) {
    throw new Error("Runtime bootstrap failed: " + JSON.stringify(initialized));
  }
  await page.evaluate(() => {
    window.__followTrackOpened = false;
    window.addEventListener("followtrack:v3-open", () => { window.__followTrackOpened = true; });
  });
  await page.locator('[data-open-quest="track-1"]').click();
  await page.waitForTimeout(30);
  const count = await page.locator("#moduleList .ft-v2-module").count();
  const expectedModules = items.filter(item => item.item_type === "module" && !item.parent_item_id).length;
  if (count !== expectedModules) {
    const diagnostic = await page.evaluate(() => ({
      opened: window.__followTrackOpened,
      html: document.getElementById("moduleList")?.innerHTML,
      track: window.FollowTrackSupabase?.client ? "client-present" : "client-missing"
    }));
    throw new Error("Expected " + expectedModules + " modules but found " + count + ". Runtime diagnostic: " + JSON.stringify(diagnostic));
  }
}

const fixtureItems = [
  { id: "module-1", track_id: "track-1", parent_item_id: null, item_key: "foundation", item_type: "module", title: "Foundations", position: 0, dependencies: [] },
  { id: "item-1", track_id: "track-1", parent_item_id: "module-1", item_key: "intro", item_type: "lesson", title: "Core concepts", position: 0, estimated_minutes: 15, is_required: true, dependencies: [], completion_criteria: [], resources: [], content: {} },
  { id: "module-2", track_id: "track-1", parent_item_id: null, item_key: "practice", item_type: "module", title: "Practice", position: 1, dependencies: ["foundation"] },
  { id: "item-2", track_id: "track-1", parent_item_id: "module-2", item_key: "exercise", item_type: "exercise", title: "Apply the concepts", position: 0, estimated_minutes: 20, is_required: true, dependencies: ["intro"], completion_criteria: [], resources: [], content: {} },
  { id: "item-3", track_id: "track-1", parent_item_id: "module-2", item_key: "project", item_type: "project", title: "Build a project", position: 1, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: [], resources: [], content: {} },
];

test("renders the dynamic curriculum and track metadata", async ({ page }) => {
  await mountRuntime(page, { items: fixtureItems });
  await expect(page.locator("#welcomeHeading")).toContainText("AI Learning Track");
  await expect(page.locator("#moduleList")).toContainText("Core concepts");
  await expect(page.locator("#moduleList")).toContainText("Apply the concepts");
  await expect(page.locator("#moduleList [data-toggle-item='item-2']")).toBeDisabled();
});

test("filters topics, practice, challenges and progress views", async ({ page }) => {
  await mountRuntime(page, { items: fixtureItems });
  await page.locator('[data-view="topics"]').click();
  await expect(page.locator("#moduleList")).toContainText("Core concepts");
  await expect(page.locator("#moduleList")).not.toContainText("Apply the concepts");

  await page.locator('[data-view="coding"]').click();
  await expect(page.locator("#moduleList")).toContainText("Apply the concepts");
  await expect(page.locator("#moduleList")).not.toContainText("Core concepts");

  await page.locator('[data-view="workspace"]').click();
  await expect(page.locator("#moduleList")).toContainText("Build a project");
  await expect(page.locator("#moduleList")).not.toContainText("Apply the concepts");

  await page.locator('[data-view="completed"]').click();
  await expect(page.locator("#moduleList .ft-v2-empty")).toBeVisible();
});

test("unlocks dependent activities after prerequisite completion", async ({ page }) => {
  await mountRuntime(page, { items: fixtureItems });
  await page.locator('[data-toggle-item="item-1"]').click();
  await expect(page.locator('[data-toggle-item="item-2"]')).toBeEnabled();
  await expect(page.locator('[data-toggle-item="item-1"]')).toContainText("Completed");
});

test("shows a recoverable error when progress cannot be saved", async ({ page }) => {
  await mountRuntime(page, { items: fixtureItems, failProgressSave: true });
  await page.locator('[data-toggle-item="item-1"]').click();
  await expect(page.locator(".ft-v2-error")).toContainText("Simulated progress save failure");
  await expect(page.locator('[data-toggle-item="item-1"]')).toContainText("Retry save");
});


const hierarchicalItems = [
  { id: "m-1", track_id: "track-1", parent_item_id: null, item_key: "foundations", item_type: "module", title: "Foundations", position: 0, dependencies: [] },
  { id: "s-1", track_id: "track-1", parent_item_id: "m-1", item_key: "core-concepts", item_type: "section", title: "Core concepts", position: 0, dependencies: [] },
  { id: "t-1", track_id: "track-1", parent_item_id: "s-1", item_key: "variables", item_type: "lesson", title: "Variables and values", position: 0, estimated_minutes: 20, is_required: true, dependencies: [], completion_criteria: ["Explain a variable"], resources: [], content: { explanation: "A variable stores a value." } },
  { id: "s-2", track_id: "track-1", parent_item_id: "m-1", item_key: "guided-practice", item_type: "section", title: "Guided practice", position: 1, dependencies: ["core-concepts"] },
  { id: "t-2", track_id: "track-1", parent_item_id: "s-2", item_key: "first-exercise", item_type: "exercise", title: "Complete a first exercise", position: 0, estimated_minutes: 25, is_required: true, dependencies: ["variables"], completion_criteria: ["Submit a working solution"], resources: [], content: {} }
];

test("renders the required module, section and topic hierarchy", async ({ page }) => {
  await mountRuntime(page, { items: hierarchicalItems, schemaVersion: 3 });
  await expect(page.locator("#moduleList .ft-v2-module")).toHaveCount(1);
  await expect(page.locator("#moduleList .ft-v2-section")).toHaveCount(2);
  await expect(page.locator("#moduleList")).toContainText("Core concepts");
  await expect(page.locator("#moduleList")).toContainText("Variables and values");
  await expect(page.locator('[data-toggle-item="t-2"]')).toBeDisabled();
});

test("section prerequisites unlock the next section after topic completion", async ({ page }) => {
  await mountRuntime(page, { items: hierarchicalItems, schemaVersion: 3 });
  await page.locator('[data-toggle-item="t-1"]').click();
  await expect(page.locator('[data-toggle-item="t-2"]')).toBeEnabled();
});

test("offline topic completion is queued locally until reconnection", async ({ page }) => {
  await mountRuntime(page, { items: fixtureItems });
  await page.evaluate(() => Object.defineProperty(navigator, "onLine", { configurable: true, value: false }));
  await page.locator('[data-toggle-item="item-1"]').click();
  await expect(page.locator("#moduleList")).toContainText("Saved on this device");
  const queue = await page.evaluate(() => JSON.parse(localStorage.getItem("followtrack:v3:pending:user-1:track-1") || "[]"));
  expect(queue).toHaveLength(1);
  expect(queue[0].itemId).toBe("item-1");
});


test("sections can be inspected independently and collapsed without affecting siblings", async ({ page }) => {
  await mountRuntime(page, { items: hierarchicalItems, schemaVersion: 3 });
  const first = page.locator('.ft-v2-section[data-section-id="s-1"]');
  const second = page.locator('.ft-v2-section[data-section-id="s-2"]');
  await expect(first).toHaveAttribute("open", "");
  await expect(second).toHaveAttribute("open", "");
  await first.locator(":scope > summary").click();
  await expect(first.locator('[data-toggle-item="t-1"]')).toBeHidden();
  await expect(second.locator('[data-toggle-item="t-2"]')).toBeVisible();
  await first.locator(":scope > summary").click();
  await expect(first.locator('[data-toggle-item="t-1"]')).toBeVisible();
});


test("renders official exam and global resource links from persisted track metadata", async ({ page }) => {
  await mountRuntime(page, {
    items: hierarchicalItems,
    schemaVersion: 3,
    curriculumMetadata: {
      track: {
        examTargets: [{
          name: "Official certification guide",
          jurisdictionOrBody: "Example Board",
          officialUrl: "https://example.org/exam",
          verification: "unverified",
          notes: "Check the current candidate handbook."
        }]
      },
      globalResources: [{
        title: "Official learning resources",
        url: "https://example.org/resources",
        provider: "Example",
        resourceType: "documentation",
        access: "free",
        verification: "unverified",
        whyRelevant: "Primary reference material."
      }]
    }
  });
  const links = page.locator("#ft-v3-track-resources a");
  await expect(links).toHaveCount(2);
  await expect(links.nth(0)).toHaveAttribute("href", "https://example.org/exam");
  await expect(links.nth(1)).toHaveAttribute("href", "https://example.org/resources");
});


test("track owner can load and save the complete hierarchical curriculum", async ({ page }) => {
  await page.setContent(`
    <main>
      <h1 id="welcomeHeading"></h1><p id="welcomeDescription"></p>
      <div id="trackHomePage"></div><div class="top-right"></div>
      <div class="shell"><nav><button data-view="modules">Journey</button></nav></div>
      <div id="moduleList"></div><footer class="footer"></footer>
      <button data-open-quest="track-owner">Open track</button>
    </main>
  `);
  const track = {
    id: "track-owner", owner_id: "user-1", name: "Owner curriculum",
    subtitle: "A test track", description: "Test description", schema_version: 3,
    curriculum_metadata: {
      format: "follow-track-curriculum", schemaVersion: 3, promptVersion: "3.0.0",
      track: {
        name: "Owner curriculum", subtitle: "A test track", description: "Test description",
        domain: "Programming", goal: "Learn Python", desiredOutcome: "Build a small app",
        startingLevel: "Beginner", assumptions: [], estimatedDurationMinutes: 60,
        recommendedWeeklyMinutes: 60, successCriteria: [], examTargets: []
      },
      globalResources: [], assessmentPlan: { diagnostic: null, checkpoints: [], finalEvidence: [] },
      generationNotes: { structureRationale: "Test", coverageChecks: [], limitations: [] }
    }
  };
  const items = [
    { id: "10000000-0000-4000-8000-000000000001", track_id: "track-owner", parent_item_id: null, item_key: "foundations", item_type: "module", title: "Foundations", description: "Start here", position: 0, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: [], resources: [], content: {} },
    { id: "20000000-0000-4000-8000-000000000002", track_id: "track-owner", parent_item_id: "10000000-0000-4000-8000-000000000001", item_key: "python-basics", item_type: "section", title: "Python basics", description: "Core section", position: 0, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: [], resources: [], content: {} },
    { id: "30000000-0000-4000-8000-000000000003", track_id: "track-owner", parent_item_id: "20000000-0000-4000-8000-000000000002", item_key: "variables", item_type: "lesson", title: "Variables", description: "Learn variables", position: 0, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: ["Explain a variable"], resources: [], content: { explanation: "A variable stores a value." } }
  ];
  await page.evaluate(({ track, items }) => {
    window.confirm = () => true;
    const client = {
      auth: { getUser: async () => ({ data: { user: { id: "user-1" } }, error: null }) },
      from(table) {
        const q = { select() { return this; }, eq() { return this; },
          single: async () => ({ data: track, error: null }),
          maybeSingle: async () => ({ data: track, error: null }),
          order: async () => ({ data: items, error: null }),
          in: async () => ({ data: [], error: null })
        };
        return q;
      },
      rpc: async (name, args) => { window.__lastRpc = { name, args }; return { data: "track-owner", error: null }; }
    };
    window.FollowTrackSupabase = { client };
  }, { track, items });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-first-track-runtime.js") });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-curriculum-editor.js") });
  await page.locator('[data-open-quest="track-owner"]').click();
  const edit = page.getByRole("button", { name: "Edit AI curriculum" });
  await expect(edit).toBeVisible();
  await edit.click();
  const textarea = page.locator(".ft-curriculum-editor-json");
  await expect(textarea).toHaveValue(/Python basics/);
  const pack = await textarea.inputValue();
  const edited = JSON.parse(pack);
  edited.modules[0].sections[0].topics[0].title = "Variables — edited";
  await textarea.fill(JSON.stringify(edited, null, 2));
  await page.getByRole("button", { name: "Save curriculum" }).click();
  await expect.poll(() => page.evaluate(() => window.__lastRpc?.name)).toBe("save_ai_track_v3");
  const saved = await page.evaluate(() => window.__lastRpc.args.p_curriculum.modules[0].sections[0].topics[0].title);
  expect(saved).toBe("Variables — edited");
});


test("rejected owner submission can be edited and resubmitted for admin review", async ({ page }) => {
  await page.setContent(`
    <main><h1 id="welcomeHeading"></h1><p id="welcomeDescription"></p>
      <div id="trackHomePage"></div><div class="top-right"></div><div id="moduleList"></div>
    </main>
  `);
  const track = {
    id: "track-owner", owner_id: "user-1", name: "Owner curriculum",
    subtitle: "A test track", description: "Test description", schema_version: 3,
    approval_status: "rejected",
    curriculum_metadata: {
      format: "follow-track-curriculum", schemaVersion: 3, promptVersion: "3.0.0",
      track: {
        name: "Owner curriculum", subtitle: "A test track", description: "Test description",
        domain: "Programming", goal: "Learn Python", desiredOutcome: "Build a small app",
        startingLevel: "Beginner", assumptions: [], estimatedDurationMinutes: 60,
        recommendedWeeklyMinutes: 60, successCriteria: [], examTargets: []
      },
      globalResources: [], assessmentPlan: { diagnostic: null, checkpoints: [], finalEvidence: [] },
      generationNotes: { structureRationale: "Test", coverageChecks: [], limitations: [] }
    }
  };
  const items = [
    { id: "10000000-0000-4000-8000-000000000001", track_id: "track-owner", parent_item_id: null, item_key: "foundations", item_type: "module", title: "Foundations", description: "Start here", position: 0, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: [], resources: [], content: {} },
    { id: "20000000-0000-4000-8000-000000000002", track_id: "track-owner", parent_item_id: "10000000-0000-4000-8000-000000000001", item_key: "python-basics", item_type: "section", title: "Python basics", description: "Core section", position: 0, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: [], resources: [], content: {} },
    { id: "30000000-0000-4000-8000-000000000003", track_id: "track-owner", parent_item_id: "20000000-0000-4000-8000-000000000002", item_key: "variables", item_type: "lesson", title: "Variables", description: "Learn variables", position: 0, estimated_minutes: 60, is_required: true, dependencies: [], completion_criteria: ["Explain a variable"], resources: [], content: { explanation: "A variable stores a value." } }
  ];
  await page.evaluate(({ track, items }) => {
    window.confirm = () => true;
    const client = {
      auth: { getUser: async () => ({ data: { user: { id: "user-1" } }, error: null }) },
      from() { return { select() { return this; }, eq() { return this; },
        single: async () => ({ data: track, error: null }),
        order: async () => ({ data: items, error: null }),
        in: async () => ({ data: [], error: null })
      }; },
      rpc: async (name, args) => {
        window.__lastRpc = { name, args };
        if (name === "get_my_ai_submission_v3") {
          const curriculum = {
            ...track.curriculum_metadata,
            modules: [{
              id: items[0].id, key: items[0].item_key, title: items[0].title, summary: items[0].description,
              position: 0, estimatedMinutes: 60, prerequisiteModuleKeys: [],
              sections: [{
                id: items[1].id, key: items[1].item_key, title: items[1].title, summary: items[1].description,
                position: 0, estimatedMinutes: 60, prerequisiteSectionKeys: [],
                topics: [{
                  id: items[2].id, key: items[2].item_key, type: items[2].item_type, title: items[2].title,
                  description: items[2].description, position: 0, estimatedMinutes: 60, required: true,
                  completionCriteria: items[2].completion_criteria, content: items[2].content, resources: [], dependsOnKeys: []
                }]
              }]
            }]
          };
          return { data: { approvalStatus: "rejected", curriculum }, error: null };
        }
        if (name === "resubmit_ai_track_v3") track.approval_status = "pending";
        return { data: "track-owner", error: null };
      }
    };
    window.FollowTrackSupabase = { client };
  }, { track, items });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-first-track-runtime.js") });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-curriculum-editor.js") });
  await page.evaluate(() => window.FollowTrackCurriculumEditor.openForTrack("track-owner"));
  const textarea = page.locator(".ft-curriculum-editor-json");
  await expect(page.getByRole("button", { name: "Save and resubmit" })).toBeVisible();
  const pack = JSON.parse(await textarea.inputValue());
  pack.modules[0].sections[0].topics[0].title = "Variables — revised";
  await textarea.fill(JSON.stringify(pack, null, 2));
  await page.getByRole("button", { name: "Save and resubmit" }).click();
  await expect.poll(() => page.evaluate(() => window.__lastRpc?.name)).toBe("resubmit_ai_track_v3");
  await expect.poll(() => page.evaluate(() => window.__lastRpc?.args?.p_curriculum?.modules?.[0]?.sections?.[0]?.topics?.[0]?.title)).toBe("Variables — revised");
});


test("learner view renders the full instructional content generated for each topic", async ({ page }) => {
  const richItems = hierarchicalItems.map(item => item.id === "t-1" ? {
    ...item,
    content: {
      learningObjectives: ["Understand variables"],
      keyIdeas: ["A variable names a stored value."],
      explanation: "A variable is a named place for a value.",
      workedExamples: [{ problem: "Set x to 5", solution: "x = 5" }],
      commonMistakes: ["Confusing assignment with equality."],
      steps: ["Open your editor", "Write the assignment"],
      practice: ["Create two variables"],
      reflectionPrompts: ["What changes when the value changes?"],
      expectedOutput: "The program prints 5.",
      starterCode: "x = 5\\nprint(x)"
    }
  } : item);
  await mountRuntime(page, { items: richItems, schemaVersion: 3 });
  await expect(page.locator("#moduleList")).toContainText("A variable names a stored value.");
  await expect(page.locator("#moduleList")).toContainText("Set x to 5");
  await expect(page.locator("#moduleList")).toContainText("Confusing assignment with equality.");
  await expect(page.locator("#moduleList")).toContainText("What changes when the value changes?");
  await expect(page.locator("#moduleList .ft-v2-code")).toContainText("print(x)");
});


test("sections containing only optional topics do not deadlock later prerequisites", async ({ page }) => {
  const optionalItems = [
    { id: "m-a", track_id: "track-1", parent_item_id: null, item_key: "optional-foundation", item_type: "module", title: "Optional foundation", position: 0, dependencies: [] },
    { id: "s-a", track_id: "track-1", parent_item_id: "m-a", item_key: "optional-reading", item_type: "section", title: "Optional reading", position: 0, dependencies: [] },
    { id: "t-a", track_id: "track-1", parent_item_id: "s-a", item_key: "extra-reading", item_type: "reading", title: "Extra reading", position: 0, estimated_minutes: 10, is_required: false, dependencies: [], completion_criteria: [], resources: [], content: {} },
    { id: "m-b", track_id: "track-1", parent_item_id: null, item_key: "main-practice", item_type: "module", title: "Main practice", position: 1, dependencies: ["optional-foundation"] },
    { id: "s-b", track_id: "track-1", parent_item_id: "m-b", item_key: "main-section", item_type: "section", title: "Main section", position: 0, dependencies: [] },
    { id: "t-b", track_id: "track-1", parent_item_id: "s-b", item_key: "main-exercise", item_type: "exercise", title: "Main exercise", position: 0, estimated_minutes: 20, is_required: true, dependencies: [], completion_criteria: ["Complete the exercise"], resources: [], content: {} }
  ];
  await mountRuntime(page, { items: optionalItems, schemaVersion: 3 });
  await expect(page.locator('[data-toggle-item="t-b"]')).toBeEnabled();
});
