(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const welcome = $("learningGuideWelcome");
  const session = $("learningGuideSession");
  const thread = $("learningGuideThread");
  const composer = $("learningGuideComposer");
  const answerInput = $("conversationAnswer");
  const sendButton = $("learningGuideSend");
  const skipButton = $("learningGuideSkip");
  const finishButton = $("learningGuideFinishNow");
  const completeCard = $("learningGuideComplete");
  const promptActions = $("conversationPromptActions");
  const promptPreview = $("learningGuidePromptPreviewText");
  const progressBar = $("learningGuideProgressBar");
  const progressLabel = $("learningGuideProgressLabel");
  const stepCount = $("learningGuideStepCount");
  const startButton = $("learningGuideStart");
  const localAIButton = $("learningGuideEnableAI");
  const localAIButtonLabel = $("learningGuideAIButtonLabel");
  const aiLoad = $("learningGuideAILoad");
  const aiStatus = $("learningGuideAIStatus");
  const aiProgressBar = $("learningGuideAIProgressBar");
  const recommendations = $("learningGuideRecommendations");

  if (!welcome || !session || !thread || !composer || !answerInput || !sendButton) return;

  const MAX_TURNS = 6;
  const SESSION_LIMIT_MS = 5 * 60 * 1000;
  const AI_REPLY_LIMIT_MS = 2500;
  const REQUIRED_FIELDS = ["goal", "level", "mainGoal"];
  const profile = {
    goal: "",
    level: "",
    mainGoal: "",
    learnerName: "",
    rewardPreference: ""
  };

  const STOP_WORDS = new Set([
    "a","an","and","are","as","at","be","become","by","do","for","from","get",
    "how","i","in","into","is","it","me","my","of","on","or","the","to","want",
    "what","with","you","your","learn","learning","study","studying","beginner",
    "intermediate","advanced","level","course","track","roadmap"
  ]);
  const ON_TOPIC_WORDS = new Set([
    "learn","learning","study","skill","skills","developer","development","engineer",
    "engineering","career","job","project","build","create","create","interview",
    "exam","certification","practice","course","roadmap","technology","tech",
    "python","java","javascript","typescript","react","angular","node","spring",
    "backend","frontend","ai","machine","data","sql","cloud","aws","api","apis",
    "beginner","intermediate","advanced","basics","experience","experience"
  ]);
  const LEVEL_CUES = /\b(beginner|intermediate|advanced|novice|not sure|new to|no experience|no prior|no coding|never coded|starting from scratch|know|used|have used|tried|know the basics|basic knowledge|comfortable with|familiar with|worked with|worked as|built|studied|studying|student|college|university|self-taught|professional experience|already know|years? of experience)\b/i;
  const OUTCOME_CUES = /\b(become|career|job|role|interview|pass|certification|certified|build|create|develop|launch|deploy|production|portfolio|project|work as|freelance|understand|master|confidence|independently|real-world|real work|practice|promotion|qualify|transition|solve|perform)\b/i;

  let messages = [];
  let turns = 0;
  let currentField = "goal";
  let startedAt = 0;
  let deadline = 0;
  let timerHandle = null;
  let active = false;
  let complete = false;
  let busy = false;
  let localAIReady = false;
  let localAILoading = false;
  let localAIRequestInFlight = false;
  let localAIUnavailableForSession = false;
  let localHistory = [];
  let speechUtterance = null;

  function make(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function cleanText(value, max = 3000) {
    return String(value || "").replace(/\s+/g, " ").trim().slice(0, max);
  }

  function tokens(value) {
    return cleanText(value, 6000).toLocaleLowerCase()
      .replace(/[^a-z0-9+#.\s-]/g, " ")
      .split(/\s+/)
      .filter(word => word.length > 1 && !STOP_WORDS.has(word));
  }

  function hasField(key) {
    return Boolean(cleanText(profile[key]));
  }

  function missingFields() {
    return REQUIRED_FIELDS.filter(key => !hasField(key));
  }

  function inferOutcome(value) {
    const text = cleanText(value);
    const explicit = text.match(/\b(?:so i can|so that i can|to be able to|my target is to|my target is|success looks like|by the end i want to|i want to build|i want to create|i want to develop|i need to pass|i want to pass|prepare for)\s+(.+)/i);
    if (explicit) return cleanText(explicit[1].replace(/[.!?]+$/, ""), 1200);
    if (/\b(build and deploy|design and build|pass the|clear the|ship a|launch a|develop and deploy|implement and test)\b/i.test(text)) {
      return text;
    }
    return "";
  }

  function messageIsOnTopic(value) {
    const text = cleanText(value);
    if (!hasField("goal")) {
      if (/^(who|when|where|why|what is|what was|define|explain|calculate|translate|tell me a joke|tell me about|what's the weather|what is the weather)\\b/i.test(text)) {
        return false;
      }
      return /\\b(i want to become|i would like to become|i'd like to become|i want to be|i would like to be|i'd like to be|i want to learn|i need to learn|i am learning|i'm learning|learn|study|skill|career|developer|engineer|python|java|javascript|react|angular|backend|frontend|data|design|marketing|finance|law|medical|language|exam|certification|project|cybersecurity|devops|product manager|ux|ui|cloud|accounting|biology|chemistry|physics|mathematics|spanish|french)\\b/i.test(text);
    }
    // Each answer must address the field currently being asked. A mention of
    // the goal's keyword alone is not enough to legitimise an unrelated query.
    if (currentField === "level") {
      return LEVEL_CUES.test(text);
    }
    if (currentField === "outcome") {
      return OUTCOME_CUES.test(text) || /\b(so i can|to be able to|for my career|for my work|my target is)\b/i.test(text);
    }
    const words = tokens(text);
    if (!words.length) return false;
    return words.some(word => ON_TOPIC_WORDS.has(word));
  }

  function nextField() {
    if (!hasField("goal")) return "goal";
    if (!hasField("level")) return "level";
    if (!hasField("mainGoal")) return "outcome";
    return "";
  }

  function questionFor(field) {
    if (field === "goal") {
      return "What do you want to learn or become? Name the subject, skill or role. You can describe it in one sentence or give me the full picture.";
    }
    if (field === "level") {
      return "Where are you starting from? Tell me what you already know, what you have tried, and whether you are a beginner or have some experience.";
    }
    if (field === "outcome") {
      return "What should you be able to do by the end of this track? For example, build a real project, become job-ready, pass an exam or perform better in interviews.";
    }
    return "";
  }

  function acknowledgeAndAsk(value, field) {
    const shortGoal = cleanText(profile.goal, 100);
    if (field === "level") {
      return `Got it — we're shaping a track around ${shortGoal || "your learning goal"}. ${questionFor("level")}`;
    }
    if (field === "outcome") {
      return "That gives me the starting point. " + questionFor("outcome");
    }
    return questionFor(field);
  }

  function syncHiddenFields() {
    const fieldMap = {
      goal: "simpleTrackIdea",
      level: "simpleLevel",
      mainGoal: "simpleGoal",
      learnerName: "simpleLearnerName",
      rewardPreference: "simpleRewardPreference"
    };
    Object.entries(fieldMap).forEach(([key, id]) => {
      const field = $(id);
      if (!field) return;
      field.value = profile[key] || "";
      field.dispatchEvent(new Event("input", { bubbles: true }));
      field.dispatchEvent(new Event("change", { bubbles: true }));
    });
  }

  function updatePromptPreview() {
    if (!promptPreview || !window.FollowTrackPromptBuilder?.build) return;
    try {
      promptPreview.value = window.FollowTrackPromptBuilder.build();
    } catch (error) {
      console.error("Could not update the custom track prompt:", error);
      promptPreview.value = "The custom track prompt could not be prepared. Your learning brief is still available.";
    }
  }

  function updateProgress() {
    const left = Math.max(0, deadline - Date.now());
    const minutes = Math.floor(left / 60000);
    const seconds = Math.floor((left % 60000) / 1000);
    const label = `${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`;
    const captured = REQUIRED_FIELDS.filter(hasField).length;
    if (progressBar) progressBar.style.width = Math.round(captured / 3 * 100) + "%";
    if (progressLabel) {
      progressLabel.textContent = complete
        ? "Your brief is ready"
        : `${captured} of 3 essentials · ${label} remaining`;
    }
    if (stepCount) stepCount.textContent = complete
      ? "BRIEF READY"
      : `${turns} / ${MAX_TURNS} MESSAGES`;
    if (finishButton) finishButton.hidden = !hasField("goal") || complete;
  }

  function stopSpeech() {
    if (!("speechSynthesis" in window)) return;
    window.speechSynthesis.cancel();
    speechUtterance = null;
  }

  function addSpeechControl(bubble, text) {
    if (!("speechSynthesis" in window) || typeof window.SpeechSynthesisUtterance !== "function") return;
    const button = make("button", "learning-guide-listen", "▶ Read aloud");
    button.type = "button";
    button.addEventListener("click", () => {
      stopSpeech();
      speechUtterance = new SpeechSynthesisUtterance(text);
      speechUtterance.lang = "en-US";
      speechUtterance.rate = 0.98;
      button.textContent = "Ⅱ Speaking…";
      speechUtterance.onend = () => {
        speechUtterance = null;
        button.textContent = "▶ Read aloud";
      };
      speechUtterance.onerror = () => {
        speechUtterance = null;
        button.textContent = "▶ Read aloud";
      };
      window.speechSynthesis.speak(speechUtterance);
    });
    bubble.appendChild(button);
  }

  function renderThread() {
    stopSpeech();
    thread.replaceChildren();
    messages.forEach(message => {
      const row = make("div", "learning-guide-message " + (message.role === "user" ? "is-user" : "is-agent"));
      if (message.role === "assistant") row.appendChild(make("span", "learning-guide-message-avatar", "F"));
      const bubble = make("div", "learning-guide-message-bubble");
      bubble.appendChild(make("div", "learning-guide-message-label",
        message.role === "user" ? "YOU" : "FOLLOW TRACK GUIDE"));
      bubble.appendChild(make("p",
        message.role === "user" ? "learning-guide-answer" : "learning-guide-help",
        message.content));
      if (message.role === "assistant") addSpeechControl(bubble, message.content);
      row.appendChild(bubble);
      thread.appendChild(row);
    });

    if (busy) {
      const row = make("div", "learning-guide-message is-agent");
      row.appendChild(make("span", "learning-guide-message-avatar", "F"));
      const bubble = make("div", "learning-guide-message-bubble");
      bubble.appendChild(make("span", "learning-guide-typing", "Preparing your next track question…"));
      row.appendChild(bubble);
      thread.appendChild(row);
    }
    requestAnimationFrame(() => { thread.scrollTop = thread.scrollHeight; });
    updateProgress();
  }

  function appendMessage(role, content) {
    messages.push({ role, content: cleanText(content, 1800) });
    renderThread();
  }

  function askNext() {
    currentField = nextField();
    if (!currentField) {
      void finishBrief("Your learning goal, starting point and target outcome are clear.");
      return;
    }
    appendMessage("assistant", acknowledgeAndAsk("", currentField));
  }

  function captureProfile(value) {
    const text = cleanText(value);
    if (!hasField("goal")) profile.goal = text;
    else if (currentField === "level" && !hasField("level")) profile.level = text;
    else if (currentField === "outcome" && !hasField("mainGoal")) profile.mainGoal = text;

    // Capture additional details when the learner puts them in one message.
    if (!hasField("level") && LEVEL_CUES.test(text)) profile.level = text;
    if (!hasField("mainGoal")) {
      const outcome = inferOutcome(text);
      if (outcome) profile.mainGoal = outcome;
    }
    syncHiddenFields();
  }

  function getFallbackReply() {
    const missing = nextField();
    return missing
      ? acknowledgeAndAsk("", missing)
      : "I have the essentials. I’ll check whether a matching track already exists in your library catalogue.";
  }

  async function tryOptionalLocalAI() {
    if (!localAIReady || localAIRequestInFlight || localAIUnavailableForSession ||
        !window.FollowTrackLocalAgent?.isReady()) return null;
    localAIRequestInFlight = true;
    const request = window.FollowTrackLocalAgent.respond(localHistory, profile);
    const timeout = new Promise(resolve => window.setTimeout(() => resolve(null), AI_REPLY_LIMIT_MS));
    request.then(() => { localAIRequestInFlight = false; }, () => { localAIRequestInFlight = false; });
    try {
      const result = await Promise.race([request, timeout]);
      if (!result) {
        localAIUnavailableForSession = true;
        return null;
      }
      const updated = result.profile || {};
      ["goal", "level", "mainGoal", "learnerName", "rewardPreference"].forEach(key => {
        if (!hasField(key) && typeof updated[key] === "string" && cleanText(updated[key])) {
          profile[key] = cleanText(updated[key]);
        }
      });
      syncHiddenFields();
      if (nextField() && typeof result.reply === "string" && result.reply.trim() &&
          !/joke|president|weather|recipe|homework answer/i.test(result.reply)) {
        return cleanText(result.reply, 700);
      }
    } catch (error) {
      localAIUnavailableForSession = true;
      console.warn("Optional local AI timed out or failed; the instant guide will continue.", error);
    }
    return null;
  }

  async function processAnswer(value) {
    if (!active || complete || busy) return;
    turns += 1;
    appendMessage("user", value);

    if (!messageIsOnTopic(value)) {
      const redirect = "I’m focused only on creating your Follow Track learning plan. I can’t help with unrelated questions here. Let’s get back to your learning goal: " +
        (currentField === "level" ? questionFor("level") : currentField === "outcome" ? questionFor("outcome") : questionFor("goal"));
      localHistory.push({ role: "user", content: value }, { role: "assistant", content: redirect });
      appendMessage("assistant", redirect);
      if (turns >= MAX_TURNS) void finishBrief("I’ve reached the six-message limit, so I’ll prepare the best brief from the learning details you shared.");
      return;
    }

    captureProfile(value);
    localHistory.push({ role: "user", content: value });
    currentField = nextField();
    if (!currentField) {
      void finishBrief("I have enough information to recommend a suitable learning track.");
      return;
    }
    if (turns >= MAX_TURNS) {
      void finishBrief("I’ve reached the six-message limit. I’ll prepare a brief from what you shared, and you can refine it later.");
      return;
    }

    busy = true;
    renderThread();
    let reply = getFallbackReply();
    const optionalReply = await tryOptionalLocalAI();
    currentField = nextField();
    if (!currentField) {
      busy = false;
      void finishBrief("Your learning goal, current level and target outcome are clear. I’ll check the catalogue for a matching track.");
      return;
    }
    if (optionalReply) reply = optionalReply;
    busy = false;
    localHistory.push({ role: "assistant", content: reply });
    appendMessage("assistant", reply);
    currentField = nextField();
  }

  function appendCustomDraftAction() {
    if (!recommendations) return;
    const card = make("article", "learning-guide-custom-draft-card");
    const copy = make("div", "learning-guide-custom-draft-copy");
    copy.append(
      make("span", "learning-guide-eyebrow", "CUSTOM TRACK"),
      make("h5", "", "Create an editable starter track"),
      make("p", "", "No catalogue match? Save a five-module starter structure from your brief, then expand and edit it in the track editor.")
    );
    const button = make("button", "builder-secondary learning-guide-custom-draft", "Create custom starter track");
    button.type = "button";
    button.addEventListener("click", async () => {
      if (button.disabled) return;
      button.disabled = true;
      button.textContent = "Creating and saving…";
      try {
        const createDraft = window.FollowTrackDashboard?.createCustomDraft;
        if (typeof createDraft !== "function") throw new Error("The custom track builder is not ready. Refresh the page and try again.");
        await createDraft({ ...profile });
      } catch (error) {
        button.disabled = false;
        button.textContent = "Try creating the custom track again";
        card.appendChild(make("p", "learning-guide-catalogue-status", error?.message || "The custom track could not be created."));
      }
    });
    card.append(copy, button);
    recommendations.appendChild(card);
  }

  async function loadRecommendations() {
    if (!recommendations) return;
    recommendations.hidden = false;
    recommendations.replaceChildren();
    const heading = make("div", "learning-guide-recommendations-heading");
    heading.append(
      make("span", "learning-guide-eyebrow", "MATCHED FROM YOUR CATALOGUE"),
      make("h4", "", "Tracks that fit your goal")
    );
    recommendations.appendChild(heading);
    const status = make("p", "learning-guide-catalogue-status", "Looking for a matching track…");
    recommendations.appendChild(status);

    if (!window.FollowTrackCatalogue?.recommend) {
      status.textContent = "Catalogue search is unavailable. You can still use the custom-track option below.";
      appendCustomDraftAction();
      return;
    }
    try {
      const matches = await window.FollowTrackCatalogue.recommend(profile, 3);
      recommendations.replaceChildren(heading);
      if (!matches.length) {
        recommendations.appendChild(make("p", "learning-guide-catalogue-status",
          "No close catalogue match was found. You can continue with a custom track below."));
        appendCustomDraftAction();
        return;
      }
      matches.forEach((track, index) => {
        const card = make("article", "learning-guide-recommendation-card");
        const rank = make("span", "learning-guide-recommendation-rank", index === 0 ? "BEST MATCH" : "CATALOGUE MATCH");
        const title = make("h5", "", track.name || "Learning track");
        const description = make("p", "", track.subtitle || track.description || "A curated learning path.");
        const matchesLabel = make("small", "learning-guide-match-terms",
          track.matched_terms?.length ? "Matched: " + track.matched_terms.join(" · ") : "Based on your learning goal");
        const button = make("button", "builder-primary learning-guide-enroll", "Add to my dashboard and open");
        button.type = "button";
        button.addEventListener("click", async () => {
          if (button.disabled) return;
          button.disabled = true;
          button.textContent = "Adding track…";
          try {
            const opener = window.FollowTrackDashboard?.enrollAndOpen;
            if (typeof opener !== "function") throw new Error("The dashboard could not open the selected track. Refresh the page and try again.");
            await opener(track.id);
          } catch (error) {
            button.disabled = false;
            button.textContent = "Try again";
            status.textContent = error?.message || "Could not add this track. Please try again.";
          }
        });
        card.append(rank, title, description, matchesLabel, button);
        recommendations.appendChild(card);
      });
      recommendations.appendChild(make("p", "learning-guide-catalogue-note",
        "Adding a track saves it to your account and opens it in your dashboard. Your progress starts separately from other learners."));
      appendCustomDraftAction();
    } catch (error) {
      recommendations.replaceChildren(heading, make("p", "learning-guide-catalogue-status",
        error?.message || "Could not search the catalogue. Try again or create a custom track."));
      appendCustomDraftAction();
    }
  }

  async function finishBrief(message) {
    if (complete) return;
    complete = true;
    active = false;
    busy = false;
    if (timerHandle) window.clearInterval(timerHandle);
    timerHandle = null;
    stopSpeech();
    syncHiddenFields();
    updatePromptPreview();
    appendMessage("assistant", message || "Your learning brief is ready. I’ll look for a matching catalogue track first.");
    if (composer) composer.hidden = true;
    if (completeCard) completeCard.hidden = false;
    if (promptActions) promptActions.hidden = false;
    if (finishButton) finishButton.hidden = true;
    if (completeCard) {
      const copy = completeCard.querySelector("p");
      if (copy) copy.textContent = "Your learning brief is ready. I’ll first check the Follow Track catalogue for something that already matches. You can still build a custom track if no match fits.";
    }
    updateProgress();
    await loadRecommendations();
  }

  function resetConversation() {
    stopSpeech();
    if (timerHandle) window.clearInterval(timerHandle);
    timerHandle = null;
    messages = [];
    localHistory = [];
    turns = 0;
    currentField = "goal";
    startedAt = 0;
    deadline = 0;
    active = false;
    complete = false;
    busy = false;
    localAIUnavailableForSession = false;
    Object.keys(profile).forEach(key => { profile[key] = ""; });
    syncHiddenFields();
    if (recommendations) {
      recommendations.hidden = true;
      recommendations.replaceChildren();
    }
    if (promptActions) promptActions.hidden = true;
    if (completeCard) completeCard.hidden = true;
    if (composer) composer.hidden = true;
    welcome.hidden = false;
    session.hidden = true;
    answerInput.value = "";
    updateProgress();
    renderThread();
  }

  function startConversation() {
    resetConversation();
    active = true;
    startedAt = Date.now();
    deadline = startedAt + SESSION_LIMIT_MS;
    welcome.hidden = true;
    session.hidden = false;
    if (composer) composer.hidden = false;
    if (completeCard) completeCard.hidden = true;
    if (promptActions) promptActions.hidden = true;
    if (recommendations) recommendations.hidden = true;
    if (progressBar) progressBar.style.width = "0%";
    if (sendButton) {
      sendButton.disabled = false;
      sendButton.textContent = "Send answer ↑";
    }
    appendMessage("assistant",
      "I’m your Follow Track builder. I’ll help shape a learning track—not answer general questions. What do you want to learn or become?");
    answerInput.placeholder = "Example: I want to become a Python backend developer…";
    answerInput.focus();
    timerHandle = window.setInterval(() => {
      if (!active || complete) return;
      updateProgress();
      if (Date.now() >= deadline) {
        void finishBrief("Time is up. I’ll prepare the best learning brief from the details you shared.");
      }
    }, 1000);
    updateProgress();
  }

  async function submitAnswer(event) {
    if (event) event.preventDefault();
    if (!active || busy || complete) return;
    sendButton.disabled = true;
    await (window.FollowTrackVoiceInput?.stop?.() || Promise.resolve());
    const value = cleanText(answerInput.value);
    if (!value) {
      answerInput.setCustomValidity("Add a short answer before sending.");
      answerInput.reportValidity();
      answerInput.setCustomValidity("");
      answerInput.focus();
      sendButton.disabled = false;
      return;
    }
    answerInput.value = "";
    await processAnswer(value);
    sendButton.disabled = complete || busy;
    if (active && !complete) answerInput.focus();
  }

  async function startOptionalAI() {
    if (localAILoading) return;
    const agent = window.FollowTrackLocalAgent;
    if (!agent) {
      if (aiStatus) aiStatus.textContent = "The optional local AI component could not be loaded. The instant guide is ready to use.";
      return;
    }
    if (!agent.isSupported()) {
      if (aiStatus) {
        aiStatus.classList.add("is-error");
        aiStatus.textContent = "This browser does not support WebGPU. The instant guide works without it.";
      }
      return;
    }
    localAILoading = true;
    if (localAIButton) localAIButton.disabled = true;
    if (localAIButtonLabel) localAIButtonLabel.textContent = "Preparing optional model…";
    if (aiLoad) aiLoad.hidden = false;
    if (aiStatus) {
      aiStatus.classList.remove("is-error");
      aiStatus.textContent = "Downloading the optional 0.5B local model. You can keep using the guide while this prepares.";
    }
    if (aiProgressBar) aiProgressBar.style.width = "2%";
    try {
      await agent.initialize(report => {
        if (aiStatus && report?.text) aiStatus.textContent = report.text;
        if (aiProgressBar && Number.isFinite(report?.progress)) {
          aiProgressBar.style.width = Math.max(2, Math.min(100, report.progress * 100)) + "%";
        }
      });
      localAIReady = true;
      if (aiStatus) aiStatus.textContent = "Optional private AI is ready. The instant guide remains available.";
      if (localAIButtonLabel) localAIButtonLabel.textContent = "Private AI ready";
    } catch (error) {
      if (aiStatus) {
        aiStatus.classList.add("is-error");
        aiStatus.textContent = error?.message || "The optional model could not load. Continue with the instant guide.";
      }
      if (localAIButtonLabel) localAIButtonLabel.textContent = "Try optional AI again";
    } finally {
      localAILoading = false;
      if (localAIButton) localAIButton.disabled = false;
    }
  }

  function finishNow() {
    if (!active || complete || !hasField("goal")) return;
    void finishBrief("You chose to finish the brief now. I’ll use the learning information you’ve shared and show any close catalogue matches.");
  }

  startButton?.addEventListener("click", startConversation);
  localAIButton?.addEventListener("click", startOptionalAI);
  $("learningGuideRestart")?.addEventListener("click", resetConversation);
  $("builderClose")?.addEventListener("click", resetConversation);
  $("builderOverlay")?.addEventListener("click", event => {
    if (event.target === $("builderOverlay")) resetConversation();
  });
  finishButton?.addEventListener("click", finishNow);
  skipButton?.addEventListener("click", finishNow);

  composer.addEventListener("submit", submitAnswer);
  answerInput.addEventListener("keydown", event => {
    if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
      event.preventDefault();
      void submitAnswer();
    }
  });

  window.addEventListener("pagehide", () => {
    stopSpeech();
    if (timerHandle) window.clearInterval(timerHandle);
  });

  window.FollowTrackLearningGuide = Object.freeze({
    start: startConversation,
    reset: resetConversation,
    finish: finishNow,
    getProfile: () => ({ ...profile })
  });
})();