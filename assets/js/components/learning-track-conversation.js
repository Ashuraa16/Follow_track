(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const fields = {
    goal: "ftBriefGoal",
    currentLevel: "ftBriefLevel",
    desiredOutcome: "ftBriefOutcome",
    availableTime: "ftBriefTime",
    timeline: "ftBriefTimeline"
  };
  const profile = { goal: "", currentLevel: "", desiredOutcome: "", availableTime: "", timeline: "", goalCategory: null, preferences: null, locale: document.documentElement.lang || navigator.language || null, context: null };
  const clean = value => String(value || "").trim();
  function readForm() {
    Object.entries(fields).forEach(([key, id]) => { const node = $(id); profile[key] = node ? clean(node.value) : ""; });
    const goal = profile.goal.toLowerCase();
    profile.goalCategory = /python|java|program|coding|software|data|ai|sql|cloud|security|angular|react|backend|frontend/.test(goal) ? "technology"
      : /career|job|role|interview|promotion/.test(goal) ? "career"
      : /exam|certification|certificate|test|upsc|cat|gate/.test(goal) ? "exam"
      : /language|spanish|french|english|japanese/.test(goal) ? "language" : "general";
    return { ...profile };
  }
  Object.values(fields).forEach(id => $(id)?.addEventListener("input", readForm));
  window.FollowTrackLearningGuide = Object.freeze({
    getProfile: readForm,
    reset: () => { Object.values(fields).forEach(id => { const node = $(id); if (node) node.value = ""; }); readForm(); }
  });
  $("learningGuidePreparePrompt")?.addEventListener("click", () => {
    const brief = readForm();
    const status = $("trackCreateStatus");
    if (!brief.goal) {
      if (status) status.textContent = "Enter your learning goal to continue.";
      $("ftBriefGoal")?.focus();
      return;
    }
    if (status) status.textContent = "";
  });
})();