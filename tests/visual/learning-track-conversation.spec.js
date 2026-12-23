const { test, expect } = require("@playwright/test");
const path = require("node:path");

test("learning brief uses clickable choices without removing free-text answers", async ({ page }) => {
  await page.setContent(`
    <section id="learningGuideWelcome"><button id="learningGuideStart">Start</button></section>
    <section id="learningGuideSession" hidden>
      <div id="learningGuideThread"></div>
      <form id="learningGuideComposer"><textarea id="conversationAnswer"></textarea><button id="learningGuideSend" type="submit">Send</button></form>
    </section>
    <button id="learningGuideSkip"></button><button id="learningGuideFinishNow"></button>
    <div id="learningGuideComplete" hidden></div><div id="conversationPromptActions" hidden></div>
    <textarea id="learningGuidePromptPreviewText"></textarea><div id="learningGuidePromptPreview"></div>
    <div id="learningGuideProgressBar"></div><div id="learningGuideProgressLabel"></div><div id="learningGuideStepCount"></div>
    <div id="learningGuideRecommendations"></div><button id="learningGuideRestart"></button>
    <button id="builderClose"></button><div id="builderOverlay"></div>
    <input id="simpleTrackIdea"><input id="simpleLevel"><input id="simpleGoal">
    <input id="simpleLearnerName"><input id="simpleRewardPreference">
    <div id="copyStatus"></div><div id="promptLivePill"></div>
  `);
  await page.addScriptTag({ path: path.join(process.cwd(), "assets/js/components/learning-track-conversation.js") });
  await page.locator("#learningGuideStart").click();
  await expect(page.locator(".learning-guide-choice")).toHaveCount(6);
  await page.getByRole("button", { name: "Technical skill" }).click();
  await expect(page.locator("#learningGuideThread")).toContainText("Which exact subject");
  expect(await page.evaluate(() => window.FollowTrackLearningGuide.getProfile().goalCategory)).toBe("Learn a technical skill");
  await page.locator("#conversationAnswer").fill("Python for backend development");
  await page.locator("#learningGuideSend").click();
  await expect(page.locator(".learning-guide-choice")).toHaveCount(6);
  expect(await page.evaluate(() => window.FollowTrackLearningGuide.getProfile().goal)).toBe("Python for backend development");
});
