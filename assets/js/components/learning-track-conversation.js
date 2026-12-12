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
  const completeCard = $("learningGuideComplete");
  const promptActions = $("conversationPromptActions");
  const promptPreview = $("learningGuidePromptPreviewText");
  const progressBar = $("learningGuideProgressBar");
  const progressLabel = $("learningGuideProgressLabel");
  const stepCount = $("learningGuideStepCount");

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
  let currentStep = -1;
  let draftAnswer = "";

  function make(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function stopSpeaking() {
    if (window.speechSynthesis) window.speechSynthesis.cancel();
  }

  function stopVoiceInput() {
    return window.FollowTrackVoiceInput?.stop?.() || Promise.resolve();
  }

  function speakQuestion(step) {
    if (!("speechSynthesis" in window) || typeof window.SpeechSynthesisUtterance !== "function") return;
    stopSpeaking();
    const utterance = new SpeechSynthesisUtterance(step.question + " " + step.help + " Example: " + step.example);
    utterance.lang = "en-US";
    utterance.rate = 0.96;
    utterance.pitch = 1;
    window.speechSynthesis.speak(utterance);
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

    if ("speechSynthesis" in window && typeof window.SpeechSynthesisUtterance === "function") {
      const listen = make("button", "learning-guide-listen", "▶ Listen to this question");
      listen.type = "button";
      listen.setAttribute("aria-label", "Read question " + (index + 1) + " aloud");
      listen.addEventListener("click", () => speakQuestion(step));
      bubble.appendChild(listen);
    }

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
    thread.appendChild(message);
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

  function updatePromptPreview() {
    if (!promptPreview || !window.FollowTrackPromptBuilder || typeof window.FollowTrackPromptBuilder.build !== "function") return;
    try {
      promptPreview.value = window.FollowTrackPromptBuilder.build();
    } catch (error) {
      console.error("Could not generate the learning track prompt preview:", error);
      promptPreview.value = "The prompt preview could not be generated. Review your answers and try again.";
    }
  }

  function updateProgress() {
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
    stopSpeaking();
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

  async function editAnswer(index) {
    if (index < 0 || index >= steps.length) return;
    await stopVoiceInput();
    draftAnswer = answers[steps[index].key] || "";
    for (let cursor = index; cursor < steps.length; cursor += 1) answers[steps[cursor].key] = "";
    currentStep = index;
    syncHiddenFields();
    if (promptActions) promptActions.hidden = true;
    completeCard.hidden = true;
    renderThread();
  }

  function startConversation() {
    stopSpeaking();
    stopVoiceInput();
    steps.forEach(step => { answers[step.key] = ""; });
    currentStep = 0;
    draftAnswer = "";
    syncHiddenFields();
    welcome.hidden = true;
    session.hidden = false;
    if (promptActions) promptActions.hidden = true;
    completeCard.hidden = true;
    renderThread();
  }

  function resetConversation() {
    stopSpeaking();
    stopVoiceInput();
    currentStep = -1;
    draftAnswer = "";
    steps.forEach(step => { answers[step.key] = ""; });
    answerInput.value = "";
    syncHiddenFields();
    session.hidden = true;
    welcome.hidden = false;
    completeCard.hidden = true;
    if (promptActions) promptActions.hidden = true;
    if (promptPreview) promptPreview.value = "";
    renderThread();
  }

  async function submitAnswer(event) {
    if (event) event.preventDefault();
    if (currentStep < 0 || currentStep >= steps.length) return;
    sendButton.disabled = true;
    await stopVoiceInput();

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
  }

  $("learningGuideStart")?.addEventListener("click", startConversation);
  $("learningGuideRestart")?.addEventListener("click", resetConversation);
  composer.addEventListener("submit", submitAnswer);
  skipButton?.addEventListener("click", async () => {
    if (currentStep < 0 || currentStep >= steps.length || !steps[currentStep].optional) return;
    answerInput.value = "";
    await submitAnswer();
  });

  answerInput.addEventListener("input", () => {
    draftAnswer = answerInput.value;
  });
  answerInput.addEventListener("keydown", event => {
    if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
      event.preventDefault();
      submitAnswer();
    }
  });

  if (promptPreview) {
    promptPreview.addEventListener("focus", () => {
      updatePromptPreview();
    });
  }

  window.addEventListener("beforeunload", stopSpeaking);
})();