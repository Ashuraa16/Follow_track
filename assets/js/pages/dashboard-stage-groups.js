/* Follow Path dashboard presentation layer.
   Keeps the canonical curriculum and progress records intact; only groups the visible
   module cards into three progressively disclosed learning stages. */
(() => {
  const root = document.getElementById("moduleList");
  if (!root || !("MutationObserver" in window)) return;

  const stageNames = [
    { title: "Start here", description: "Build the foundations before moving ahead." },
    { title: "Build your skills", description: "Work through the core concepts and guided practice." },
    { title: "Apply and master", description: "Turn what you know into practical work and revision." }
  ];

  let scheduled = false;
  const groupVisibleModules = () => {
    scheduled = false;
    const cards = Array.from(root.children).filter(node =>
      node instanceof HTMLElement && node.matches(".module[id^='mod-']")
    );
    if (!cards.length || root.querySelector(":scope > .learning-stage")) return;

    const total = Math.max(cards.length, Number(document.getElementById("navModuleCount")?.textContent) || cards.length);
    const stageCount = Math.min(3, total);
    const groups = Array.from({ length: stageCount }, () => []);
    cards.forEach(card => {
      const match = card.id.match(/^mod-(\d+)$/);
      const index = match ? Number(match[1]) : 0;
      const stageIndex = Math.min(stageCount - 1, Math.floor(index * stageCount / total));
      groups[stageIndex].push(card);
    });

    const fragment = document.createDocumentFragment();
    groups.forEach((items, index) => {
      if (!items.length) return;
      const stage = document.createElement("details");
      stage.className = "learning-stage";
      stage.dataset.stage = String(index + 1);
      const completed = items.filter(card => {
        const value = Number(card.querySelector(".module-pct")?.textContent?.replace("%", "") || 0);
        return value >= 100;
      }).length;
      const average = Math.round(items.reduce((sum, card) =>
        sum + Number(card.querySelector(".module-pct")?.textContent?.replace("%", "") || 0), 0) / items.length);
      stage.open = index === 0 || items.some(card => card.classList.contains("open"));

      const summary = document.createElement("summary");
      summary.innerHTML =
        '<span class="learning-stage-number">' + String(index + 1).padStart(2, "0") + '</span>' +
        '<span class="learning-stage-copy"><b>' + stageNames[index].title + '</b>' +
        '<small>' + stageNames[index].description + '</small></span>' +
        '<span class="learning-stage-progress">' + completed + ' / ' + items.length + ' complete' +
        '<i style="--stage-progress:' + average + '%"></i></span>';
      const body = document.createElement("div");
      body.className = "learning-stage-modules";
      items.forEach(card => body.appendChild(card));
      stage.append(summary, body);
      fragment.appendChild(stage);
    });
    root.replaceChildren(fragment);
  };

  const observer = new MutationObserver(() => {
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(groupVisibleModules);
  });
  observer.observe(root, { childList: true });
  groupVisibleModules();
})();
