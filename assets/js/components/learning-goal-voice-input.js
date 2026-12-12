(() => {
  "use strict";

  const textarea = document.getElementById("simpleTrackIdea");
  const button = document.getElementById("learningGoalVoiceButton");
  const buttonText = document.getElementById("learningGoalVoiceButtonText");
  const languageSelect = document.getElementById("learningGoalVoiceLanguage");
  const status = document.getElementById("learningGoalVoiceStatus");
  if (!textarea || !button || !buttonText || !languageSelect || !status) return;

  const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!Recognition) {
    button.disabled = true;
    button.title = "Live speech recognition is not supported in this browser.";
    status.textContent = "Live voice typing is not supported in this browser. Use your device keyboard's microphone or type your goal.";
    return;
  }

  let recognition = null;
  let listening = false;
  let prefix = "";
  let suffix = "";
  let finalTranscript = "";
  let interimTranscript = "";
  let lastError = "";
  let updatingFromSpeech = false;
  let insertedCursor = 0;
  let preferredLocal = false;

  function setButtonState(active) {
    listening = active;
    button.classList.toggle("is-listening", active);
    button.setAttribute("aria-pressed", String(active));
    button.setAttribute("aria-label", active ? "Stop voice typing" : "Start voice typing");
    buttonText.textContent = active ? "Stop" : "Speak";
    languageSelect.disabled = active;
  }

  function setStatus(message, kind) {
    status.textContent = message;
    status.classList.toggle("is-listening", kind === "listening");
    status.classList.toggle("is-error", kind === "error");
  }

  function buildValue() {
    let spoken = finalTranscript + interimTranscript;
    if (spoken && prefix && !/\\s$/.test(prefix)) spoken = " " + spoken;
    if (spoken && suffix && !/^\\s/.test(suffix)) spoken += " ";
    return prefix + spoken + suffix;
  }

  function renderTranscript() {
    const value = buildValue();
    updatingFromSpeech = true;
    textarea.value = value;
    insertedCursor = value.length - suffix.length;
    try { textarea.setSelectionRange(insertedCursor, insertedCursor); } catch (_) {}
    textarea.dispatchEvent(new Event("input", { bubbles: true }));
    updatingFromSpeech = false;
  }

  function errorMessage(code) {
    const messages = {
      "not-allowed": "Microphone access is blocked. Allow microphone access for this site in your browser settings.",
      "service-not-allowed": "The browser's speech service is unavailable. Try Chrome or your device keyboard's microphone.",
      "audio-capture": "No microphone was detected. Check your device's microphone connection and permissions.",
      "no-speech": "No speech was detected. Tap Speak and try again.",
      "network": "The browser speech service could not connect. Check your internet connection and try again.",
      "language-not-supported": "That speech language is not supported by this browser. Choose another language.",
      "language-unavailable": "The on-device speech language pack is unavailable. Try another language or browser.",
      "bad-grammar": "The browser could not process this speech request. Try again."
    };
    return messages[code] || "Voice typing stopped unexpectedly. Try again or type your learning goal.";
  }

  function finishRecognition() {
    const hadError = Boolean(lastError);
    setButtonState(false);
    recognition = null;
    if (hadError) setStatus(lastError, "error");
    else if ((finalTranscript + interimTranscript).trim()) {
      setStatus("Voice text added. Review and edit your learning goal before copying the prompt.");
    } else {
      setStatus("No speech was captured. Tap Speak and try again.");
    }
    textarea.focus();
    try { textarea.setSelectionRange(insertedCursor, insertedCursor); } catch (_) {}
  }

  function startRecognition() {
    try {
      recognition = new Recognition();
      recognition.lang = languageSelect.value || "en-IN";
      recognition.continuous = true;
      recognition.interimResults = true;
      recognition.maxAlternatives = 1;
      if ("processLocally" in recognition && preferredLocal) recognition.processLocally = true;

      const start = textarea.selectionStart ?? textarea.value.length;
      const end = textarea.selectionEnd ?? textarea.value.length;
      prefix = textarea.value.slice(0, start);
      suffix = textarea.value.slice(end);
      finalTranscript = "";
      interimTranscript = "";
      lastError = "";
      insertedCursor = start;

      setButtonState(true);
      setStatus(preferredLocal
        ? "Starting private on-device voice typing…"
        : "Connecting to your microphone…", "listening");

      recognition.onstart = () => {
        setStatus(preferredLocal
          ? "Listening on this device. Speak naturally; tap Stop when finished."
          : "Listening… Speak naturally. Your browser handles speech recognition; tap Stop when finished.", "listening");
      };

      recognition.onresult = event => {
        let finalText = "";
        let interimText = "";
        for (let index = 0; index < event.results.length; index += 1) {
          const result = event.results[index];
          const transcript = result[0]?.transcript || "";
          if (result.isFinal) finalText += transcript;
          else interimText += transcript;
        }
        finalTranscript = finalText;
        interimTranscript = interimText;
        renderTranscript();
        setStatus(interimText
          ? "Listening… " + interimText
          : "Listening… Recognized words are appearing in the field.", "listening");
      };

      recognition.onerror = event => {
        if (event.error === "aborted") return;
        lastError = errorMessage(event.error);
        setStatus(lastError, "error");
      };

      recognition.onend = finishRecognition;
      recognition.start();
    } catch (error) {
      recognition = null;
      setButtonState(false);
      setStatus(error?.name === "NotAllowedError"
        ? "Microphone access is blocked. Allow microphone access for this site."
        : "Could not start voice typing. Check microphone permission and try again.", "error");
    }
  }

  button.addEventListener("click", () => {
    if (listening && recognition) {
      setStatus("Finishing your voice input…", "listening");
      recognition.stop();
      return;
    }
    startRecognition();
  });

  function checkOnDeviceAvailability() {
    preferredLocal = false;
    if (typeof Recognition.available !== "function") return;
    Recognition.available({ langs: [languageSelect.value], processLocally: true })
      .then(result => {
        preferredLocal = result === "available";
        if (preferredLocal && !listening) {
          setStatus("On-device speech is available. Audio can stay on your device. Tap Speak to start.");
        }
      })
      .catch(() => { preferredLocal = false; });
  }

  languageSelect.addEventListener("change", () => {
    setStatus("Speech language: " + languageSelect.options[languageSelect.selectedIndex].text + ". Tap Speak when ready.");
    checkOnDeviceAvailability();
  });

  textarea.addEventListener("input", () => {
    if (!updatingFromSpeech && listening && recognition) {
      lastError = "Voice typing stopped because the text was edited manually.";
      recognition.abort();
    }
  });

  window.addEventListener("pagehide", () => {
    if (recognition) {
      try { recognition.abort(); } catch (_) {}
    }
  });

  checkOnDeviceAvailability();
})();