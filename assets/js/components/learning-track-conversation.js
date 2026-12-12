(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const welcome = $("learningGuideWelcome");
  const session = $("learningGuideSession");
  const thread = $("learningGuideThread");
  const composer = $("learningGuideComposer");
  const answerInput = $("conversationAnswer");
  const skipButton = $("learningGuideSkip");
  const sendButton = $("learningGuideSend");
  const finishNowButton = $("learningGuideFinishNow");
  const completeCard = $("learningGuideComplete");
  const promptActions = $("conversationPromptActions");
  const promptPreview = $("learningGuidePromptPreviewText");
  const progressBar = $("learningGuideProgressBar");
  const progressLabel = $("learningGuideProgressLabel");
  const stepCount = $("learningGuideStepCount");
  const enableAIButton = $("learningGuideEnableAI");
  const aiButtonLabel = $("learningGuideAIButtonLabel");
  const aiLoad = $("learningGuideAILoad");
  const aiStatus = $("learningGuideAIStatus");
  const aiProgressBar = $("learningGuideAIProgressBar");

  if (!welcome || !session || !thread || !composer || !answerInput) return;

  const steps = [
    {
      key: "goal",
      field: "simpleTrackIdea",
      question: "What do you want to learn or accomplish?",
      help: "Tell me the full picture. Mention the subject, skills, technologies, role, project, exam or anything else that matters. Long answers are welcome.",
      example: "I want to become a job-ready Java Spring Boot developer. I know Java basics, and I want to learn REST APIs, security, SQL, testing and deployment, then build a production-style project.",
      placeholder: "Describe your learning goal in your own words…",
      optional: false
    },
    {
      key: "level",
      field: "simpleLevel",
      question: "Where are you starting from today?",
      help: "There are no fixed levels here. Explain what you already know, what you have tried, what you feel confident about and what is still new to you.",
      example: "I understand Java syntax, OOP and SQL basics. I have made small console projects, but I have not built a Spring Boot API or deployed an application yet.",
      placeholder: "Tell me about your current knowledge and experience…",
      optional: false
    },
    {
      key: "mainGoal",
      field: "simpleGoal",
      question: "What would success look like for you?",
      help: "Describe what you want to be able to do after completing this track. It can be a career move, interview, certification, work outcome, personal project or something completely different.",
      example: "I want to clear backend developer interviews, confidently explain system design basics and independently build, test and deploy a secure REST API.",
      placeholder: "Describe the outcome you want to achieve…",
      optional: false
    },
    {
      key: "learnerName",
      field: "simpleLearnerName",
      question: "What should I call you?",
      help: "Your name or preferred nickname can be used to personalise your learning track. This is optional.",
      example: "Alex, Sam, or simply leave this blank.",
      placeholder: "Your name or nickname…",
      optional: true
    },
    {
      key: "rewardPreference",
      field: "simpleRewardPreference",
      question: "What kind of rewards genuinely motivate you?",
      help: "Think about small rewards for daily progress and bigger rewards for milestones. They do not need to cost money—choose things you actually enjoy.",
      example: "A gaming break after a focused session, a favourite coffee after finishing a module, and a movie night after completing the whole track.",
      placeholder: "Describe the rewards that would keep you motivated…",
      optional: true
    }
  ];

  const answers = Object.fromEntries(steps.map(step => [step.key, ""]));
  const smartProfile = { goal: "", level: "", mainGoal: "", learnerName: "", rewardPreference: "" };
  let currentStep = -1;
  let draftAnswer = "";
  let smartMode = false;
  let smartComplete = false;
  let smartHistory = [];
  let smartMessages = [];
  let smartTyping = false;
  let smartRequestBusy = false;
  let activeUtterance = null;
  let activeSpeechControls = null;
  let aiLoading = false;

  function make(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function speechAvailable() {
    return "speechSynthesis" in window && typeof window.SpeechSynthesisUtterance === "function";
  }

  function resetSpeechControls(controls) {
    if (!controls) return;
    controls.listen.textContent = "▶ Read aloud";
    controls.listen.classList.remove("is-speaking");
    controls.listen.setAttribute("aria-label", "Read this message aloud");
    controls.listen.setAttribute("aria-pressed", "false");
    controls.stop.hidden = true;
  }

  function stopSpeaking() {
    if (!speechAvailable()) return;
    const controls = activeSpeechControls;
    activeUtterance = null;
    activeSpeechControls = null;
    window.speechSynthesis.cancel();
    resetSpeechControls(controls);
  }

  function addSpeechControls(bubble, text) {
    if (!speechAvailable()) return;
    const controlsHost = make("div", "learning-guide-speech-controls");
    const listen = make("button", "learning-guide-listen", "▶ Read aloud");
    const stop = make("button", "learning-guide-stop-speech", "■ Stop");
    listen.type = "button";
    stop.type = "button";
    stop.hidden = true;

    const controls = { listen, stop };
    listen.addEventListener("click", () => {
      const synth = window.speechSynthesis;
      if (activeUtterance && activeSpeechControls === controls) {
        if (synth.paused) {
          synth.resume();
          listen.textContent = "Ⅱ Pause";
          listen.classList.add("is-speaking");
          listen.setAttribute("aria-label", "Pause spoken message");
          listen.setAttribute("aria-pressed", "true");
        } else {
          synth.pause();
          listen.textContent = "▶ Resume";
          listen.classList.remove("is-speaking");
          listen.setAttribute("aria-label", "Resume spoken message");
          listen.setAttribute("aria-pressed", "false");
        }
        return;
      }

      stopSpeaking();
      const utterance = new SpeechSynthesisUtterance(text);
      utterance.lang = "en-US";
      utterance.rate = 0.96;
      utterance.pitch = 1;
      activeUtterance = utterance;
      activeSpeechControls = controls;
      listen.textContent = "Ⅱ Pause";
      listen.classList.add("is-speaking");
      listen.setAttribute("aria-label", "Pause spoken message");
      listen.setAttribute("aria-pressed", "true");
      stop.hidden = false;

      const finish = () => {
        if (activeUtterance !== utterance) return;
        activeUtterance = null;
        activeSpeechControls = null;
        resetSpeechControls(controls);
      };
      utterance.onend = finish;
      utterance.onerror = finish;
      utterance.onpause = () => {
        if (activeUtterance === utterance) {
          listen.textContent = "▶ Resume";
          listen.classList.remove("is-speaking");
          listen.setAttribute("aria-label", "Resume spoken message");
          listen.setAttribute("aria-pressed", "false");
        }
      };
      utterance.onresume = () => {
        if (activeUtterance === utterance) {
          listen.textContent = "Ⅱ Pause";
          listen.classList.add("is-speaking");
          listen.setAttribute("aria-label", "Pause spoken message");
          listen.setAttribute("aria-pressed", "true");
        }
      };
      synth.speak(utterance);
    });

    stop.addEventListener("click", () => {
      if (activeSpeechControls === controls) stopSpeaking();
    });

    controlsHost.append(listen, stop);
    bubble.appendChild(controlsHost);
  }

  function stopVoiceInput() {
    return window.FollowTrackVoiceInput?.stop?.() || Promise.resolve();
  }

  function speakQuestion(step) {
    const text = [step.question, step.help, "Example answer: " + step.example].join(" ");
    const bubble = make("div", "learning-guide-message-bubble");
    addSpeechControls(bubble, text);
    return bubble;
  }

  function appendAgentMessage(step, index) {
    const message = make("div", "learning-guide-message is-agent");
    message.appendChild(make("span", "learning-guide-message-avatar", "F"));

    const bubble = make("div", "learning-guide-message-bubble");
    const label = make("div", "learning-guide-message-label");
    label.appendChild(make("span", "", "FOLLOW TRACK GUIDE"));
    label.appendChild(make("span", "", "QUESTION " + (index + 1)));
    bubble.appendChild(label);
    bubble.appendChild(make("p", "learning-guide-question", step.question));
    bubble.appendChild(make("p", "learning-guide-help", step.help));

    const example = make("div", "learning-guide-example");
    example.appendChild(make("b", "", "EXAMPLE ANSWER"));
    example.appendChild(document.createTextNode(step.example));
    bubble.appendChild(example);
    addSpeechControls(bubble, [step.question, step.help, "Example answer: " + step.example].join(" "));

    message.appendChild(bubble);
    thread.appendChild(message);
  }

  function appendUserMessage(step, index, value) {
    const message = make("div", "learning-guide-message is-user");
    const bubble = make("div", "learning-guide-message-bubble");
    bubble.appendChild(make("div", "learning-guide-message-label", "YOUR ANSWER"));
    bubble.appendChild(make("p", "learning-guide-answer", value || "I'll leave this open for now."));
    const edit = make("button", "learning-guide-edit", "Edit answer");
    edit.type = "button";
    edit.addEventListener("click", () => editAnswer(index));
    bubble.appendChild(edit);
    message.appendChild(bubble);
    thread.appendChild(message);
  }

  function appendCompletionMessage() {
    const message = make("div", "learning-guide-message is-agent");
    message.appendChild(make("span", "learning-guide-message-avatar", "F"));
    const bubble = make("div", "learning-guide-message-bubble");
    bubble.appendChild(make("div", "learning-guide-message-label", "FOLLOW TRACK GUIDE"));
    bubble.appendChild(make("p", "learning-guide-question", "Thank you. I have everything I need to shape your learning track."));
    bubble.appendChild(make("p", "learning-guide-help", "Your answers have been turned into a detailed ChatGPT prompt. You can preview it, copy it, or edit any answer above—the prompt will be rebuilt from your latest responses."));
    const listen = make("button", "learning-guide-listen", "↻ Start a new conversation");
    listen.type = "button";
    listen.addEventListener("click", resetConversation);
    bubble.appendChild(listen);
    message.appendChild(bubble);
    thread.appendChild(message);
  }

  function renderSmartThread() {
    stopSpeaking();
    thread.replaceChildren();
    smartMessages.forEach((item, index) => {
      const message = make("div", "learning-guide-message " + (item.role === "user" ? "is-user" : "is-agent"));
      if (item.role === "user") {
        const bubble = make("div", "learning-guide-message-bubble");
        bubble.appendChild(make("div", "learning-guide-message-label", "YOU"));
        bubble.appendChild(make("p", "learning-guide-answer", item.content));
        message.appendChild(bubble);
      } else {
        message.appendChild(make("span", "learning-guide-message-avatar", "F"));
        const bubble = make("div", "learning-guide-message-bubble");
        const label = make("div", "learning-guide-message-label");
        label.appendChild(make("span", "", "FOLLOW TRACK GUIDE"));
        label.appendChild(make("span", "learning-guide-mode-label", "ON-DEVICE AI"));
        bubble.appendChild(label);
        bubble.appendChild(make("p", "learning-guide-help", item.content));
        addSpeechControls(bubble, item.content);
        message.appendChild(bubble);
      }
      thread.appendChild(message);
    });

    if (smartTyping) {
      const message = make("div", "learning-guide-message is-agent");
      message.appendChild(make("span", "learning-guide-message-avatar", "F"));
      const bubble = make("div", "learning-guide-message-bubble");
      const typing = make("span", "learning-guide-typing", "Thinking");
      const dots = make("span", "learning-guide-typing-dots");
      dots.append(make("i"), make("i"), make("i"));
      typing.appendChild(dots);
      bubble.appendChild(typing);
      message.appendChild(bubble);
      thread.appendChild(message);
    }

    requestAnimationFrame(() => { thread.scrollTop = thread.scrollHeight; });
  }

  function syncHiddenFields() {
    steps.forEach(step => {
      const field = $(step.field);
      if (!field) return;
      field.value = answers[step.key] || "";
      field.dispatchEvent(new Event("input", { bubbles: true }));
      field.dispatchEvent(new Event("change", { bubbles: true }));
    });
  }

  function syncSmartProfileFields() {
    answers.goal = smartProfile.goal;
    answers.level = smartProfile.level;
    answers.mainGoal = smartProfile.mainGoal;
    answers.learnerName = smartProfile.learnerName;
    answers.rewardPreference = smartProfile.rewardPreference;
    syncHiddenFields();
  }

  function updatePromptPreview() {
    if (!promptPreview || !window.FollowTrackPromptBuilder || typeof window.FollowTrackPromptBuilder.build !== "function") return;
    try {
      promptPreview.value = window.FollowTrackPromptBuilder.build();
    } catch (error) {
      console.error("Could not generate the learning track prompt preview:", error);
      promptPreview.value = "The prompt preview could not be generated. Review your answers and try again.";
    }
  }

  function smartRequiredCount() {
    return [smartProfile.goal, smartProfile.level, smartProfile.mainGoal].filter(value => String(value || "").trim()).length;
  }

  function updateProgress() {
    if (smartMode) {
      const complete = smartComplete;
      const count = smartRequiredCount();
      if (progressBar) progressBar.style.width = (complete ? 100 : Math.round(count / 3 * 100)) + "%";
      if (progressLabel) progressLabel.textContent = complete ? "Learning brief ready" : count + " of 3 essentials understood";
      if (stepCount) stepCount.textContent = complete ? "BRIEF COMPLETE" : "SMART AGENT";
      if (finishNowButton) finishNowButton.hidden = complete || count < 3;
      return;
    }

    const completed = Math.max(0, currentStep);
    const percentage = currentStep >= steps.length ? 100 : Math.round((completed / steps.length) * 100);
    if (progressBar) progressBar.style.width = percentage + "%";
    if (progressLabel) {
      progressLabel.textContent = currentStep >= steps.length
        ? "All questions completed"
        : "Question " + (currentStep + 1) + " of " + steps.length;
    }
    if (stepCount) stepCount.textContent = currentStep >= steps.length
      ? "BRIEF COMPLETE"
      : (steps.length - currentStep) + " QUESTIONS LEFT";
  }

  function renderThread() {
    if (smartMode) {
      renderSmartThread();
      composer.hidden = smartComplete;
      completeCard.hidden = !smartComplete;
      if (promptActions) promptActions.hidden = !smartComplete;
      if (skipButton) skipButton.hidden = true;
      if (sendButton) {
        sendButton.disabled = smartRequestBusy;
        sendButton.textContent = smartRequestBusy ? "Thinking…" : "Send answer";
      }
      updateProgress();
      return;
    }

    stopSpeaking();
    stopVoiceInput();
    thread.replaceChildren();

    for (let index = 0; index < currentStep && index < steps.length; index += 1) {
      appendAgentMessage(steps[index], index);
      appendUserMessage(steps[index], index, answers[steps[index].key]);
    }

    if (currentStep >= 0 && currentStep < steps.length) {
      appendAgentMessage(steps[currentStep], currentStep);
    } else if (currentStep >= steps.length) {
      appendCompletionMessage();
    }

    const isComplete = currentStep >= steps.length;
    composer.hidden = isComplete || currentStep < 0;
    completeCard.hidden = !isComplete;
    if (promptActions) promptActions.hidden = !isComplete;
    if (finishNowButton) finishNowButton.hidden = true;

    if (!isComplete && currentStep >= 0) {
      const step = steps[currentStep];
      skipButton.hidden = !step.optional;
      answerInput.placeholder = step.placeholder;
      answerInput.value = draftAnswer || "";
      answerInput.required = !step.optional;
      sendButton.textContent = currentStep === steps.length - 1 ? "Finish" : "Send answer";
      const arrow = make("span", "", "↑");
      sendButton.appendChild(arrow);
      sendButton.disabled = false;
      answerInput.focus();
    }

    updateProgress();
    requestAnimationFrame(() => { thread.scrollTop = thread.scrollHeight; });
  }

  function editAnswer(index) {
    if (index < 0 || index >= steps.length) return;
    stopVoiceInput();
    draftAnswer = answers[steps[index].key] || "";
    for (let cursor = index; cursor < steps.length; cursor += 1) answers[steps[cursor].key] = "";
    currentStep = index;
    syncHiddenFields();
    if (promptActions) promptActions.hidden = true;
    completeCard.hidden = true;
    renderThread();
  }

  function resetState() {
    steps.forEach(step => { answers[step.key] = ""; });
    Object.keys(smartProfile).forEach(key => { smartProfile[key] = ""; });
    currentStep = -1;
    draftAnswer = "";
    smartMode = false;
    smartComplete = false;
    smartHistory = [];
    smartMessages = [];
    smartTyping = false;
    smartRequestBusy = false;
    answerInput.value = "";
    syncHiddenFields();
    if (promptPreview) promptPreview.value = "";
    if (promptActions) promptActions.hidden = true;
    completeCard.hidden = true;
  }

  function startConversation() {
    stopSpeaking();
    stopVoiceInput();
    resetState();
    currentStep = 0;
    welcome.hidden = true;
    session.hidden = false;
    renderThread();
  }

  async function runSmartAgent(userMessage, isInitial = false) {
    if (smartRequestBusy) return;
    smartRequestBusy = true;
    smartTyping = true;
    if (!isInitial) smartMessages.push({ role: "user", content: userMessage });
    renderThread();
    try {
      const result = await window.FollowTrackLocalAgent.respond(smartHistory, smartProfile);
      const nextProfile = result.profile || smartProfile;
      Object.keys(smartProfile).forEach(key => {
        smartProfile[key] = typeof nextProfile[key] === "string" ? nextProfile[key].trim().slice(0, 5000) : smartProfile[key];
      });
      syncSmartProfileFields();

      let reply = result.reply;
      const requiredMissing = [
        ["goal", "what you want to learn or accomplish"],
        ["level", "what you already know and what is new to you"],
        ["mainGoal", "what success should look like for you"]
      ].filter(([key]) => !smartProfile[key]).map(([, label]) => label);

      let isComplete = result.complete === true && requiredMissing.length === 0;
      if (result.complete === true && requiredMissing.length) {
        isComplete = false;
        reply = "I'm nearly there. I still need to understand " + requiredMissing[0] + ". Could you tell me a little more?";
      }

      smartHistory.push({ role: "assistant", content: reply });
      smartMessages.push({ role: "assistant", content: reply });
      smartTyping = false;
      smartRequestBusy = false;
      answerInput.value = "";
      if (isComplete) {
        smartComplete = true;
        updatePromptPreview();
      }
      renderThread();
      if (isComplete) {
        const previewDetails = $("learningGuidePromptPreview");
        if (previewDetails) previewDetails.open = false;
      }
    } catch (error) {
      smartTyping = false;
      smartRequestBusy = false;
      if (!isInitial) {
        const last = smartMessages[smartMessages.length - 1];
        if (last?.role === "user") smartMessages.pop();
        const historyLast = smartHistory[smartHistory.length - 1];
        if (historyLast?.role === "user") smartHistory.pop();
      }
      renderThread();
      if (isInitial) {
        smartMessages.push({ role: "assistant", content: "I couldn't initialise the local agent. You can retry the AI setup or use the quick guide instead. " + (error?.message || "") });
        renderSmartThread();
      } else {
        answerInput.value = userMessage;
        const errorMessage = "I couldn't finish processing that locally. Your answer is still here—please try Send again. " + (error?.message || "");
        smartMessages.push({ role: "assistant", content: errorMessage });
        renderSmartThread();
      }
    }
  }

  function startSmartConversation() {
    stopSpeaking();
    stopVoiceInput();
    resetState();
    smartMode = true;
    currentStep = 0;
    welcome.hidden = true;
    session.hidden = false;
    if (progressLabel) progressLabel.textContent = "Getting to know your goal";
    const opening = "Start the conversation. Greet me naturally and ask what I want to achieve. Keep it warm, concise and ask only one open question.";
    smartHistory.push({ role: "user", content: opening });
    runSmartAgent(opening, true);
  }

  async function startLocalAgent() {
    if (aiLoading) return;
    if (!window.FollowTrackLocalAgent) {
      if (aiStatus) aiStatus.textContent = "The local AI component could not be loaded. Use the quick guide instead.";
      return;
    }
    if (!window.FollowTrackLocalAgent.isSupported()) {
      if (aiStatus) {
        aiStatus.textContent = "This browser does not expose WebGPU. Try a recent Chrome or Edge browser on a compatible device, or use the quick guide.";
        aiStatus.classList.add("is-error");
      }
      return;
    }
    aiLoading = true;
    enableAIButton.disabled = true;
    if (aiButtonLabel) aiButtonLabel.textContent = "Loading model…";
    if (aiLoad) aiLoad.hidden = false;
    if (aiStatus) {
      aiStatus.classList.remove("is-error");
      aiStatus.textContent = "Connecting to the local model host…";
    }
    if (aiProgressBar) aiProgressBar.style.width = "2%";
    try {
      await window.FollowTrackLocalAgent.initialize(report => {
        if (aiStatus && report?.text) aiStatus.textContent = report.text;
        if (aiProgressBar && Number.isFinite(report?.progress)) {
          aiProgressBar.style.width = Math.max(2, Math.min(100, report.progress * 100)) + "%";
        }
      });
      if (aiStatus) aiStatus.textContent = "Model ready. Starting your private learning conversation…";
      if (aiProgressBar) aiProgressBar.style.width = "100%";
      aiLoading = false;
      enableAIButton.disabled = false;
      if (aiButtonLabel) aiButtonLabel.textContent = "AI agent loaded";
      startSmartConversation();
    } catch (error) {
      aiLoading = false;
      enableAIButton.disabled = false;
      if (aiButtonLabel) aiButtonLabel.textContent = "Try loading the AI agent again";
      if (aiStatus) {
        aiStatus.classList.add("is-error");
        aiStatus.textContent = error?.message || "The local model could not be loaded. You can still use the quick guide.";
      }
    }
  }

  function finishSmartConversation() {
    if (!smartMode || smartComplete || smartRequiredCount() < 3) return;
    stopSpeaking();
    smartComplete = true;
    smartMessages.push({
      role: "assistant",
      content: "All set. I have your learning goal, your current starting point and the outcome you want. I'll leave the optional name and reward details blank and use what you've shared to build your prompt."
    });
    syncSmartProfileFields();
    updatePromptPreview();
    renderThread();
    const previewDetails = $("learningGuidePromptPreview");
    if (previewDetails) previewDetails.open = false;
  }

  function resetConversation() {
    stopSpeaking();
    stopVoiceInput();
    session.hidden = true;
    welcome.hidden = false;
    resetState();
    renderThread();
  }

  async function submitSmartAnswer(event) {
    if (event) event.preventDefault();
    if (smartRequestBusy || smartComplete) return;
    sendButton.disabled = true;
    await stopVoiceInput();
    const value = answerInput.value.trim();
    if (!value) {
      answerInput.setCustomValidity("Please share a little detail, or use Finish brief once the three essentials are covered.");
      answerInput.reportValidity();
      answerInput.setCustomValidity("");
      answerInput.focus();
      sendButton.disabled = false;
      return;
    }
    smartHistory.push({ role: "user", content: value });
    await runSmartAgent(value, false);
  }

  function submitQuickAnswer(event) {
    if (event) event.preventDefault();
    if (currentStep < 0 || currentStep >= steps.length) return;
    sendButton.disabled = true;
    return stopVoiceInput().then(() => {
      const step = steps[currentStep];
      const value = answerInput.value.trim();
      if (!value && !step.optional) {
        answerInput.setCustomValidity("Please add an answer, or describe where you are starting from.");
        answerInput.reportValidity();
        answerInput.setCustomValidity("");
        answerInput.focus();
        sendButton.disabled = false;
        return;
      }

      answers[step.key] = value;
      draftAnswer = "";
      currentStep += 1;
      syncHiddenFields();

      if (currentStep >= steps.length) {
        updatePromptPreview();
        const previewDetails = $("learningGuidePromptPreview");
        if (previewDetails) previewDetails.open = false;
      }

      renderThread();
    });
  }

  enableAIButton?.addEventListener("click", startLocalAgent);
  $("learningGuideStart")?.addEventListener("click", startConversation);
  $("learningGuideRestart")?.addEventListener("click", resetConversation);
  composer.addEventListener("submit", event => {
    if (smartMode) void submitSmartAnswer(event);
    else void submitQuickAnswer(event);
  });

  finishNowButton?.addEventListener("click", finishSmartConversation);
  skipButton?.addEventListener("click", () => {
    if (smartMode) {
      answerInput.value = "Skip the optional personal details and finish my learning brief.";
      void submitSmartAnswer();
      return;
    }
    if (currentStep < 0 || currentStep >= steps.length || !steps[currentStep].optional) return;
    answerInput.value = "";
    submitQuickAnswer();
  });

  answerInput.addEventListener("input", () => {
    draftAnswer = answerInput.value;
  });
  answerInput.addEventListener("keydown", event => {
    if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
      event.preventDefault();
      if (smartMode) void submitSmartAnswer();
      else void submitQuickAnswer();
    }
  });

  if (promptPreview) promptPreview.addEventListener("focus", updatePromptPreview);
  window.addEventListener("beforeunload", () => {
    stopSpeaking();
    if (window.speechSynthesis) window.speechSynthesis.cancel();
  });
})();