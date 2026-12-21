(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const overlay = $("builderOverlay");
  const body = overlay?.querySelector(".builder-body");
  if (!overlay || !body || $("ft-track-journey")) return;

  const guide = document.createElement("aside");
  guide.id = "ft-track-journey";
  guide.setAttribute("aria-label", "How to create a learning track");
  guide.innerHTML = `
    <div class="ft-journey-top">
      <span class="ft-journey-title">Create your track in 5 simple steps</span>
      <span class="ft-journey-status" id="ftJourneyStatus" aria-live="polite">Step 1 of 5</span>
    </div>
    <ol>
      <li data-journey-step="1"><span class="ft-journey-number">1</span><span><b>Your goal</b><small>Tell us what you want to learn</small></span></li>
      <li data-journey-step="2"><span class="ft-journey-number">2</span><span><b>Copy the prompt</b><small>We prepare it for you</small></span></li>
      <li data-journey-step="3"><span class="ft-journey-number">3</span><span><b>Use ChatGPT</b><small>Generate and download your file</small></span></li>
      <li data-journey-step="4"><span class="ft-journey-number">4</span><span><b>Upload your file</b><small>Add it to Follow Track</small></span></li>
      <li data-journey-step="5"><span class="ft-journey-number">5</span><span><b>Start learning</b><small>Open your first module</small></span></li>
    </ol>
    <p class="ft-journey-hint" id="ftJourneyHint">Start by describing your learning goal below. You do not need to know the perfect syllabus.</p>`;
  body.insertBefore(guide, body.firstElementChild);
  const oldProgress = overlay.querySelector(".track-flow-steps");
  if (oldProgress) oldProgress.hidden = true;
  const promptHeading = overlay.querySelector("#trackFlowStep2 .track-flow-card-head b");
  if (promptHeading) promptHeading.textContent = "Your prompt is ready";
  const promptHelp = overlay.querySelector("#trackFlowStep2 .track-flow-help");
  if (promptHelp) promptHelp.textContent = "Copy the prompt and paste it into ChatGPT. ChatGPT will create your full learning track and give you a file to download.";
  if ($("trackFlowCopyPrompt")) $("trackFlowCopyPrompt").textContent = "Copy prompt for ChatGPT";
  if ($("trackFlowOpenImport")) $("trackFlowOpenImport").textContent = "I downloaded my track file →";
  const importIntro = overlay.querySelector("#builderImport .import-intro p");
  if (importIntro) importIntro.textContent = "Select the file you downloaded from ChatGPT. We’ll check it before adding it to your library.";
  if ($("importDropTitle")) $("importDropTitle").textContent = "Select your downloaded track file";
  if ($("applyImport")) $("applyImport").textContent = "Add track to my library →";

  let step = 1;
  let submitted = false;
  const hints = {
    1: "Start by describing your learning goal below. You do not need to know the perfect syllabus.",
    2: "Your prompt is ready. Copy it, then paste it into ChatGPT.",
    3: "In ChatGPT, follow the prompt and download the learning track file it creates.",
    4: "Choose the file you downloaded. We will check it before adding anything.",
    5: "Your track was submitted. If approval is needed, it will appear in your library once approved."
  };
  function setStep(next) {
    step = Math.max(1, Math.min(5, next));
    guide.querySelectorAll("[data-journey-step]").forEach(item => {
      const n = Number(item.dataset.journeyStep);
      item.classList.toggle("is-current", n === step);
      item.classList.toggle("is-done", n < step);
      if (n === step) item.setAttribute("aria-current", "step");
      else item.removeAttribute("aria-current");
      const number = item.querySelector(".ft-journey-number");
      if (number) number.textContent = n < step ? "✓" : String(n);
    });
    $("ftJourneyStatus").textContent = `Step ${step} of 5`;
    $("ftJourneyHint").textContent = hints[step];
  }
  function activeTab() {
    return overlay.querySelector(".builder-tab.active")?.dataset.builderTab || "build";
  }
  function sync() {
    if (!overlay.classList.contains("open")) return;
    if (activeTab() === "import") {
      setStep(4);
      return;
    }
    if (!$("trackFlowStep2")?.hidden) {
      setStep($("trackFlowCopyStatus")?.classList.contains("is-copied") ? 3 : 2);
    } else {
      setStep(1);
    }
  }
  overlay.addEventListener("click", event => {
    const target = event.target.closest("button");
    if (!target) return;
    if (target.id === "trackCreateSubmit") setStep(2);
    if (target.id === "trackFlowCopyPrompt") {
      setStep(3);
      const status = $("trackFlowCopyStatus");
      if (status) {
        const observer = new MutationObserver(() => {
          if (status.classList.contains("is-copied")) {
            setStep(3);
            observer.disconnect();
          }
        });
        observer.observe(status, {childList:true,subtree:true,attributes:true,characterData:true});
      }
    }
    if (target.id === "trackFlowOpenImport" || target.id === "chooseImportFile") setStep(4);
    if (target.id === "applyImport") submitted = true;
  }, true);
  const observer = new MutationObserver(() => {
    sync();
    if (submitted && !overlay.classList.contains("open")) {
      submitted = false;
      setStep(5);
      const status = document.createElement("div");
      status.className = "ft-track-added-note";
      status.setAttribute("role", "status");
      status.textContent = "Your track was submitted successfully. If approval is needed, it will appear in your library once approved.";
      document.body.appendChild(status);
      window.setTimeout(() => status.remove(), 6500);
    }
  });
  observer.observe(overlay, {attributes:true,attributeFilter:["class"]});
  const stepObserver = new MutationObserver(sync);
  ["trackFlowStep2", "trackFlowCopyStatus", "builderBuild", "builderImport"].forEach(id => {
    const node = $(id);
    if (node) stepObserver.observe(node, {attributes:true,attributeFilter:["hidden","class"]});
  });
  overlay.querySelectorAll(".builder-tab").forEach(tab => tab.addEventListener("click", () => window.setTimeout(sync, 0)));
  overlay.addEventListener("change", event => {
    if (event.target?.id === "builderFile") setStep(4);
  });
  setStep(1);
})();