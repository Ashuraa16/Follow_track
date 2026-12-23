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
  const recommendations = $("learningGuideRecommendations");

  if (!welcome || !session || !thread || !composer || !answerInput || !sendButton) return;

  const MAX_TURNS = 12;
  const SESSION_LIMIT_MS = 10 * 60 * 1000;
  const REQUIRED_FIELDS = ["goalCategory", "goal", "level", "mainGoal"];
  const profile = {
    goalCategory: "",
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
    "beginner","intermediate","advanced","basics","experience","experience","upsc","ssc","gate","cat","jee","neet","aws","azure","certification","test","placement"
  ]);
  const LEVEL_CUES = /\b(beginner|intermediate|advanced|expert|novice|not sure|new to|no experience|no prior|no coding|never coded|starting from scratch|know|used|have used|tried|know the basics|basic knowledge|comfortable with|familiar with|worked with|worked as|built|studied|studying|student|college|university|self-taught|professional experience|already know|years? of experience|revision|revise|refresher|refresh|review|recap|brush up|revisit)\b/i;
  const OUTCOME_CUES = /\b(become|career|job|role|interview|pass|clear|crack|prepare|certification|certified|build|create|develop|launch|deploy|production|portfolio|project|work as|freelance|understand|master|confidence|independently|real-world|real work|practice|promotion|qualify|transition|solve|perform|revision|revise|refresher|refresh|review|recap|brush up|revisit)\b/i;

  let messages = [];
  let turns = 0;
  let currentField = "goal";
  let startedAt = 0;
  let deadline = 0;
  let timerHandle = null;
  let active = false;
  let complete = false;
  let busy = false;
  let typingMessage = "Preparing your next track question…";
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
    const explicit = text.match(/\b(?:so i can|so that i can|to be able to|my target is to|my target is|success looks like|by the end i want to|i want to build|i want to create|i want to develop|i need to pass|i want to pass|i want to clear|i want to crack|prepare for)\s+(.+)/i);
    if (explicit) return cleanText(explicit[1].replace(/[.!?]+$/, ""), 1200);
    if (/\b(build and deploy|design and build|pass the|clear the|ship a|launch a|develop and deploy|implement and test)\b/i.test(text)) {
      return text;
    }
    return "";
  }

  function messageIsOnTopic(value) {
    const text = cleanText(value);
    if (!hasField("goal")) {
      if (/^(who|when|where|why|what is|what was|define|explain|calculate|translate|tell me a joke|tell me about|what's the weather|what is the weather)\b/i.test(text)) {
        return false;
      }
      return /\b(i want to become|i would like to become|i'd like to become|i want to be|i would like to be|i'd like to be|i want to learn|i need to learn|i am learning|i'm learning|learn|study|skill|career|developer|engineer|python|java|javascript|react|angular|backend|frontend|data|design|marketing|finance|law|medical|language|exam|certification|project|cybersecurity|devops|product manager|interview|job|prepare|clear|crack|upsc|ssc|gate|cat|jee|neet|aws|azure|ux|ui|cloud|accounting|biology|chemistry|physics|mathematics|spanish|french)\b/i.test(text);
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
    if (!hasField("goalCategory")) return "goalCategory";
    if (!hasField("goal")) return "goal";
    if (!hasField("level")) return "level";
    if (!hasField("mainGoal")) return "outcome";
    return "";
  }

  function choicesFor(field) {
    const options = {
      goalCategory: [["Exam / certification","Prepare for an exam or certification"],["Technical skill","Learn a technical skill"],["Professional skill","Develop a professional skill"],["Project / portfolio","Build a project or portfolio"],["Language / creative","Learn a language or creative skill"],["Personal interest","Personal interest or practical skill"]],
      level: [["Complete beginner","Complete beginner"],["Know the basics","I know the basics"],["Some hands-on experience","I have some hands-on experience"],["Intermediate","Intermediate"],["Advanced","Advanced"],["Revision / refresher","I want a revision or refresher path"]],
      outcome: [["Build something practical","Build a real project or practical outcome"],["Pass an exam","Prepare for and pass an exam or certification"],["Become job-ready","Become job-ready for a target role"],["Improve at work","Improve performance in my current work"],["Personal growth","Learn for personal interest or personal growth"]]
    };
    return options[field] || [];
  }

  function questionFor(field) {
    if (field === "goalCategory") return "What kind of learning journey are you planning? Choose the closest fit, or type your own answer.";
    if (field === "goal") return "Which exact subject, skill, exam, role or project should the track cover? Be as specific as you can.";
    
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
    if (field === "goal") return "Good. Now name the exact subject, skill, exam or project. " + questionFor("goal");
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
    if (progressBar) progressBar.style.width = Math.round(captured / REQUIRED_FIELDS.length * 100) + "%";
    if (progressLabel) {
      progressLabel.textContent = complete
        ? "Your brief is ready"
        : `${captured} of ${REQUIRED_FIELDS.length} essentials · ${label} remaining`;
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
      speechUtterance.lang = "en-IN";
      speechUtterance.rate = 0.9;
      speechUtterance.pitch = 1.05;
      const availableVoices = window.speechSynthesis.getVoices();
      const preferredVoice = availableVoices.find(voice => /^en-IN$/i.test(voice.lang)) || availableVoices.find(voice => /^en-/i.test(voice.lang));
      if (preferredVoice) speechUtterance.voice = preferredVoice;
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
      if (message.role === "assistant" && Array.isArray(message.choices) && message.choices.length) {
        const choices = make("div", "learning-guide-choices");
        message.choices.forEach(([label, value]) => {
          const option = make("button", "learning-guide-choice", label);
          option.type = "button";
          option.addEventListener("click", () => {
            if (busy || complete || !active) return;
            choices.querySelectorAll("button").forEach(button => { button.disabled = true; });
            void processAnswer(value);
          });
          choices.appendChild(option);
        });
        bubble.appendChild(choices);
      }
      row.appendChild(bubble);
      thread.appendChild(row);
    });

    if (busy) {
      const row = make("div", "learning-guide-message is-agent");
      row.appendChild(make("span", "learning-guide-message-avatar", "F"));
      const bubble = make("div", "learning-guide-message-bubble");
      bubble.appendChild(make("span", "learning-guide-typing", typingMessage));
      row.appendChild(bubble);
      thread.appendChild(row);
    }
    requestAnimationFrame(() => { thread.scrollTop = thread.scrollHeight; });
    updateProgress();
  }

  function appendMessage(role, content, choices = []) {
    messages.push({ role, content: cleanText(content, 1800), choices: role === "assistant" ? choices : [] });
    renderThread();
  }

  function askNext() {
    currentField = nextField();
    if (!currentField) {
      void finishBrief("Your learning goal, starting point and target outcome are clear.");
      return;
    }
    appendMessage("assistant", acknowledgeAndAsk("", currentField), choicesFor(currentField));
  }

  function captureProfile(value) {
    const text = cleanText(value);
    if (currentField === "goalCategory" && !hasField("goalCategory")) {
      const knownCategories = choicesFor("goalCategory").map(option => option[1]);
      if (knownCategories.includes(text)) profile.goalCategory = text;
      else { profile.goalCategory = "Custom learning goal"; profile.goal = text; }
    } else if (currentField === "goal" && !hasField("goal")) profile.goal = text;
    else if (currentField === "level" && !hasField("level")) profile.level = /\b(revision|revise|refresher|refresh|review|recap|brush up|revisit)\b/i.test(text) ? "Has prior exposure and wants a revision/refresher path" : text;
    else if (currentField === "outcome" && !hasField("mainGoal")) profile.mainGoal = text;

    // Capture additional details when the learner puts them in one message.
      if (!hasField("level") && currentField !== "goalCategory" && LEVEL_CUES.test(text)) {
        profile.level = /\b(revision|revise|refresher|refresh|review|recap|brush up|revisit)\b/i.test(text)
          ? "Has prior exposure and wants a revision/refresher path"
          : text;
      }
    if (!hasField("mainGoal") && currentField !== "goalCategory") {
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

  async function processAnswer(value) {
    if (!active || complete || busy) return;
    turns += 1;
    appendMessage("user", value);

    // Keep the conversation cooperative: accept natural-language answers instead of
    // rejecting them with brittle keyword checks that trap learners in repeated prompts.
    captureProfile(value);
    currentField = nextField();
    if (!currentField) {
      void finishBrief("I have enough information to recommend a suitable learning track.");
      return;
    }
    if (turns >= MAX_TURNS) {
      void finishBrief("I’ve reached the conversation limit. I’ll prepare a brief from what you shared, and you can refine it later.");
      return;
    }

    typingMessage = "Preparing your next track question…";
    busy = true;
    renderThread();
    let reply = getFallbackReply();
    await new Promise(resolve => window.setTimeout(resolve, 380));
    currentField = nextField();
    if (!currentField) {
      busy = false;
      void finishBrief("Your learning goal, current level and target outcome are clear. I’ll check the catalogue for a matching track.");
      return;
    }
    busy = false;
    appendMessage("assistant", reply, choicesFor(currentField));
    currentField = nextField();
  }

  function appendCustomDraftAction() {
    if (!recommendations) return;
    const card = make("article", "learning-guide-custom-draft-card");
    const copy = make("div", "learning-guide-custom-draft-copy");
    copy.append(
      make("span", "learning-guide-eyebrow", "CUSTOM TRACK"),
      make("h5", "", "Generate your AI learning journey"),
      make("p", "", "Follow Track builds a curriculum around your goal, current level and target outcome. Its structure and activity types are chosen for your subject, not forced into a fixed template.")
    );
    const button = make("button", "builder-secondary learning-guide-custom-draft", "Generate my AI track");
    button.type = "button";
    button.addEventListener("click", async () => {
      if (button.disabled) return;
      button.disabled = true;
      button.textContent = "Generating and saving…";
      try {
        const createDraft = window.FollowTrackDashboard?.createCustomDraft;
        if (typeof createDraft !== "function") throw new Error("The custom track builder is not ready. Refresh the page and try again.");
        await createDraft({ ...profile });
      } catch (error) {
        button.disabled = false;
        button.textContent = "Retry AI generation";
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
      make("span", "learning-guide-eyebrow", "MATCHED FROM THE SHARED TRACK LIBRARY"),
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
      const matches = await window.FollowTrackCatalogue.recommend(profile, 10);
      recommendations.replaceChildren(heading);
      if (!matches.length) {
        recommendations.appendChild(make("p", "learning-guide-catalogue-status",
          "No close catalogue match was found. You can continue with a custom track below."));
        appendCustomDraftAction();
        return;
      }
      recommendations.appendChild(make("p", "learning-guide-catalogue-status", `Found ${matches.length} relevant ${matches.length === 1 ? "track" : "tracks"} in the shared library. Review the match details and add the one that fits your goal.`));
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
    typingMessage = "Generating your prompt and checking the shared track library…";
    busy = true;
    if (timerHandle) window.clearInterval(timerHandle);
    timerHandle = null;
    stopSpeech();
    syncHiddenFields();
    if (composer) composer.hidden = true;
    if (finishButton) finishButton.hidden = true;
    appendMessage("assistant", message || "I have enough detail. I’m preparing your learning brief and checking the shared track library now.");
    updateProgress();

    // Keep a visible preparation state before revealing the generated prompt.
    await new Promise(resolve => window.setTimeout(resolve, 650));
    busy = false;
    typingMessage = "Preparing your next track question…";
    // Direct AI generation replaces the old copy-a-prompt/download/import detour.
    if (promptActions) {
      promptActions.hidden = true;
      promptActions.classList.remove("is-generated");
    }
    const preview = $("learningGuidePromptPreview");
    if (preview) preview.hidden = true;
    const copyStatus = $("copyStatus");
    if (copyStatus) copyStatus.textContent = "Your brief is ready. Generate a personalised curriculum directly in Follow Track.";
    const promptPill = $("promptLivePill");
    if (promptPill) promptPill.textContent = "BRIEF READY";
    if (completeCard) completeCard.hidden = true;
    appendMessage("assistant", "Your learning brief is ready. Review the matching tracks below, or generate a new AI-built curriculum directly in Follow Track.");
    updateProgress();
    await loadRecommendations();
  }

  function resetConversation() {
    stopSpeech();
    if (timerHandle) window.clearInterval(timerHandle);
    timerHandle = null;
    messages = [];
    turns = 0;
    currentField = "goal";
    startedAt = 0;
    deadline = 0;
    active = false;
    complete = false;
    busy = false;
    typingMessage = "Preparing your next track question…";
    Object.keys(profile).forEach(key => { profile[key] = ""; });
    syncHiddenFields();
    if (recommendations) {
      recommendations.hidden = true;
      recommendations.replaceChildren();
    }
    if (promptActions) {
      promptActions.hidden = true;
      promptActions.classList.remove("is-generated");
    }
    const promptPreview = $("learningGuidePromptPreview");
    if (promptPreview) promptPreview.open = false;
    window.FollowTrackPromptBuilder?.reset?.();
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
    currentField = "goalCategory";
    appendMessage("assistant",
      "Hi! I’m your Follow Track learning assistant. I’ll collect only the details needed, then design the complete curriculum for you. Choose the closest goal type below, or type your own answer.",
      choicesFor("goalCategory"));
    answerInput.placeholder = "Tell me what you want to learn, build or prepare for…";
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

  function finishNow() {
    if (!active || complete || !hasField("goal")) return;
    void finishBrief("You chose to finish the brief now. I’ll use the learning information you’ve shared and show any close catalogue matches.");
  }

  startButton?.addEventListener("click", startConversation);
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