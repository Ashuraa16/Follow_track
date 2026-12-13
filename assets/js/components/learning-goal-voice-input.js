(() => {
  "use strict";

  const textarea = document.getElementById("conversationAnswer");
  const button = document.getElementById("learningGoalVoiceButton");
  const buttonText = document.getElementById("learningGoalVoiceButtonText");
  const status = document.getElementById("learningGoalVoiceStatus");
  if (!textarea || !button || !buttonText || !status) return;

  const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!Recognition) {
    button.disabled = true;
    button.title = "Live speech recognition is not supported in this browser.";
    status.textContent = "Live English voice typing is not supported in this browser. Use your device keyboard's microphone or type your goal.";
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
  let hasCompletedVoiceInput = false;
  let stopPromise = null;
  let stopResolver = null;

  function setButtonState(active) {
    listening = active;
    button.classList.toggle("is-listening", active);
    button.setAttribute("aria-pressed", String(active));
    button.setAttribute("aria-label", active ? "Stop voice typing" : "Start voice typing");
    buttonText.textContent = active ? "Stop" : "Speak";
  }

  function setStatus(message, kind) {
    status.textContent = message;
    status.classList.toggle("is-listening", kind === "listening");
    status.classList.toggle("is-error", kind === "error");
  }

  function buildValue() {
    let spoken = finalTranscript + interimTranscript;
    if (spoken && prefix && !/\s$/.test(prefix)) spoken = " " + spoken;
    if (spoken && suffix && !/^\s/.test(suffix)) spoken += " ";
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
      "language-not-supported": "English speech recognition is not supported by this browser. Try Chrome or use your device keyboard microphone.",
      "language-unavailable": "The on-device English speech pack is unavailable. The browser may still offer its standard speech service.",
      "bad-grammar": "The browser could not process this speech request. Try again."
    };
    return messages[code] || "Voice typing stopped unexpectedly. Try again or type your your answer.";
  }

  function finishRecognition() {
    const hadError = Boolean(lastError);
    if ((finalTranscript + interimTranscript).trim()) hasCompletedVoiceInput = true;
    setButtonState(false);
    recognition = null;
    if (hadError) setStatus(lastError, "error");
    else if ((finalTranscript + interimTranscript).trim()) {
      setStatus("Voice text added. Review your answer, then send it to your guide.");
    } else {
      setStatus("No speech was captured. Tap Speak and try again.");
    }
    textarea.focus();
    try { textarea.setSelectionRange(insertedCursor, insertedCursor); } catch (_) {}
    const resolveStop = stopResolver;
    stopResolver = null;
    stopPromise = null;
    if (resolveStop) resolveStop();
  }

  function startRecognition() {
    try {
      recognition = new Recognition();
      recognition.lang = "en-US";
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
      void stopRecognition();
      return;
    }
    startRecognition();
  });

  function stopRecognition() {
    if (!recognition || !listening) return Promise.resolve();
    if (stopPromise) return stopPromise;
    stopPromise = new Promise(resolve => {
      stopResolver = resolve;
      lastError = "";
      try { recognition.stop(); } catch (_) {
        try { recognition.abort(); } catch (_) {
          const done = stopResolver;
          stopResolver = null;
          stopPromise = null;
          if (done) done();
        }
      }
    });
    return stopPromise;
  }

  window.FollowTrackVoiceInput = Object.freeze({ stop: stopRecognition });

  function checkOnDeviceAvailability() {
    preferredLocal = false;
    if (typeof Recognition.available !== "function") return;
    Recognition.available({ langs: ["en-US"], processLocally: true })
      .then(result => {
        preferredLocal = result === "available";
        if (preferredLocal && !listening && !hasCompletedVoiceInput) {
          setStatus("On-device English speech is available. Audio can stay on your device. Tap Speak to start.");
        }
      })
      .catch(() => { preferredLocal = false; });
  }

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

  // Do not probe the experimental on-device speech service during page startup.
})();