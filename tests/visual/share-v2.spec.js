const { test, expect } = require("@playwright/test");
const fs = require("node:fs");
const path = require("node:path");

const statusScript = fs.readFileSync(path.join(__dirname, "../../assets/js/core/module-status.js"), "utf8");
const shareHtml = fs.readFileSync(path.join(__dirname, "../../pages/share.html"), "utf8");
const marker = "/* ===== share-data.js ===== */";
const start = shareHtml.indexOf(marker);
const end = shareHtml.indexOf("</script>", start);
if (start < 0 || end < 0) throw new Error("ShareData script block not found");
const shareScript = shareHtml.slice(start, end);

test("v2 share view-model reflects generic activity progress and percentages", async ({ page }) => {
  await page.setContent("<!doctype html><html><body></body></html>");
  await page.addScriptTag({ content: statusScript });
  await page.addScriptTag({ content: shareScript });
  const result = await page.evaluate(() => window.ShareData.toViewModel({
    schemaVersion: 2,
    owner: { displayName: "Test Learner", username: "tester", timezone: "UTC" },
    track: { id: "track-1", name: "Applied AI", enrolledAt: "2026-12-20T00:00:00.000Z" },
    flags: { showGlobalStats: false, showActivity: true, showCurrentFocus: true },
    modules: [{
      id: "module-1", position: 0, title: "Foundations",
      topics: [
        { id: "activity-1", title: "Python basics", position: 0, state: "completed", status: "completed", progressPercent: 100, completedAt: "2026-12-21T10:00:00.000Z" },
        { id: "activity-2", title: "Build a small API", position: 1, state: "in_progress", status: "in_progress", progressPercent: 45, completedAt: null }
      ],
      tasks: [], challenges: []
    }],
    activity: [{ day: "2026-12-21", topicsCompleted: 1, practiceCompleted: 0, interviewCompleted: 0, studySeconds: 0 }],
    sessions: { count: 0, totalSeconds: 0 }, global: null, achievementsCount: 0,
    updatedAt: "2026-12-21T10:00:00.000Z"
  }));
  expect(result.schemaVersion).toBe(2);
  expect(result.percent).toBe(73);
  expect(result.stats.map(x => x[2])).toEqual(["Modules", "Learning Activities"]);
  expect(result.mods).toHaveLength(1);
  expect(result.mods[0].p).toBe(73);
  expect(result.mods[0].items.topics[1][3]).toBe(45);
});


test("v3 share view-model preserves section labels inside the shared module", async ({ page }) => {
  await page.setContent("<!doctype html><html><body></body></html>");
  await page.addScriptTag({ content: statusScript });
  await page.addScriptTag({ content: shareScript });
  const result = await page.evaluate(() => window.ShareData.toViewModel({
    schemaVersion: 3,
    owner: { displayName: "Test Learner", username: "tester", timezone: "UTC" },
    track: { id: "track-3", name: "Applied AI", enrolledAt: "2026-12-20T00:00:00.000Z" },
    flags: { showGlobalStats: false, showActivity: true, showCurrentFocus: true },
    modules: [{
      id: "module-1", position: 0, title: "Foundations",
      sections: [{ id: "section-1", title: "Python foundations", topics: [] }],
      topics: [
        { id: "topic-1", title: "Variables", sectionTitle: "Python foundations", position: 0, state: "completed", status: "completed", progressPercent: 100, completedAt: "2026-12-21T10:00:00.000Z" },
        { id: "topic-2", title: "Functions", sectionTitle: "Python foundations", position: 1, state: "not_started", status: "not_started", progressPercent: 0, completedAt: null }
      ],
      tasks: [], challenges: []
    }],
    activity: [], sessions: { count: 0, totalSeconds: 0 }, global: null, achievementsCount: 0,
    updatedAt: "2026-12-21T10:00:00.000Z"
  }));
  expect(result.schemaVersion).toBe(3);
  expect(result.mods[0].items.topics[0][5]).toBe("Python foundations");
  expect(result.mods[0].items.topics[1][5]).toBe("Python foundations");
});
