const { test, expect } = require("@playwright/test");
const path = require("node:path");

async function mountRuntime(page, { items, progress = [], failProgressSave = false, schemaVersion = 2 } = {}) {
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
  await page.evaluate(({ items, progress, failProgressSave, schemaVersion }) => {
    const track = { id: "track-1", name: "AI Learning Track", description: "Dynamic curriculum", schema_version: schemaVersion };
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
  }, { items, progress, failProgressSave, schemaVersion });
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/ai-first-track-runtime.js") });
  await page.locator('[data-open-quest="track-1"]').click();
  await expect(page.locator("#moduleList .ft-v2-module")).toHaveCount(2);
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
