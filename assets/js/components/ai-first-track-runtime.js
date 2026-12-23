(() => {
  "use strict";
  const client = window.FollowTrackSupabase?.client;
  if (!client) return;
  const root = document.getElementById("moduleList");
  if (!root) return;

  let activeTrackId = null;
  let items = [];
  let progress = new Map();
  let activeFilter = "all";
  let loading = false;

  const esc = value => String(value ?? "").replace(/[&<>"']/g, c => ({
    "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"
  })[c]);
  const prettyType = value => String(value || "activity").replace(/_/g, " ").replace(/\b\w/g, c => c.toUpperCase());
  const percent = row => row?.status === "completed" ? 100 : Math.max(0, Math.min(100, Number(row?.progress_percent || 0)));

  function setHeading(track) {
    const heading = document.getElementById("welcomeHeading");
    if (heading) heading.innerHTML = "Master <span>" + esc(track.name || "Your learning track") + "</span>";
    const description = document.getElementById("welcomeDescription");
    if (description) description.textContent = track.description || track.subtitle || "Your AI-generated learning journey.";
    document.title = (track.name || "Learning track") + " · Follow Track";
  }

  function groupItems() {
    const modules = items.filter(item => !item.parent_item_id).sort((a,b) => a.position-b.position);
    return modules.map(module => ({
      ...module,
      children: items.filter(item => item.parent_item_id === module.id).sort((a,b) => a.position-b.position)
    }));
  }

  function itemMatchesFilter(item) {
    const state = progress.get(item.id) || {};
    if (activeFilter === "all") return true;
    if (activeFilter === "todo") return state.status !== "completed";
    if (activeFilter === "completed") return state.status === "completed";
    if (activeFilter === "review") return ["review","needs_review"].includes(String(state.status || "").toLowerCase()) || Number(state.progress_percent || 0) > 0 && state.status !== "completed";
    const type = String(item.item_type || "").toLowerCase();
    if (activeFilter === "topics") return ["lesson","concept","reading","video"].includes(type);
    if (activeFilter === "practice") return ["exercise","drill","coding_task","research_task","field_practice","simulation"].includes(type);
    if (activeFilter === "challenges") return ["project","quiz","checkpoint","review"].includes(type);
    return true;
  }

  function render() {
    if (loading) {
      root.innerHTML = '<div class="ft-v2-loading" role="status">Loading your learning journey…</div>';
      return;
    }
    const modules = groupItems();
    const itemByKey = new Map(items.map(item => [item.item_key, item]));
    const isDone = item => {
      if (!item) return false;
      if (!item.parent_item_id) {
        const required = modules.find(module => module.id === item.id)?.children.filter(child => child.is_required) || [];
        return required.length === 0 || required.every(child => progress.get(child.id)?.status === "completed");
      }
      return progress.get(item.id)?.status === "completed";
    };
    const hasUnmetDependencies = (item, module) => {
      const dependencies = [...(module.dependencies || []), ...(item.dependencies || [])];
      return dependencies.some(key => {
        const dependency = itemByKey.get(String(key));
        return dependency && !isDone(dependency);
      });
    };
    const visible = modules.map(module => ({
      ...module,
      moduleBlocked: hasUnmetDependencies(module, module),
      children: module.children.filter(itemMatchesFilter)
    })).filter(module => activeFilter === "all" || module.children.length);
    if (!visible.length) {
      root.innerHTML = '<div class="ft-v2-empty">No items in this view yet. Choose another section of your journey.</div>';
      return;
    }
    root.innerHTML = visible.map((module,index) => {
      const childRows = module.children.map(item => {
        const state = progress.get(item.id) || {};
        const done = state.status === "completed";
        const blocked = module.moduleBlocked || hasUnmetDependencies(item, module);
        const pct = percent(state);
        const criteria = Array.isArray(item.completion_criteria) ? item.completion_criteria : [];
        const resources = Array.isArray(item.resources) ? item.resources : [];
        const content = item.content && typeof item.content === "object" ? item.content : {};
        return '<article class="ft-v2-item ' + (done ? "is-complete" : "") + '" data-item-id="' + esc(item.id) + '">' +
          '<div class="ft-v2-item-main"><span class="ft-v2-item-type">' + esc(prettyType(item.item_type)) + '</span>' +
          '<h4>' + esc(item.title) + '</h4><p>' + esc(item.description || "") + '</p>' +
          (content.instructions ? '<p class="ft-v2-instructions">' + esc(content.instructions) + '</p>' : '') +
          (criteria.length ? '<details class="ft-v2-details"><summary>Completion criteria</summary><ul>' + criteria.map(x=>'<li>'+esc(x)+'</li>').join("") + '</ul></details>' : '') +
          (resources.length ? '<div class="ft-v2-resources">' + resources.map(r=>'<a href="'+esc(r.url)+'" target="_blank" rel="noopener noreferrer">'+esc(r.title || r.provider || "Open resource")+'</a>').join("") + '</div>' : '') +
          '</div><div class="ft-v2-item-actions"><span>' + (Number(item.estimated_minutes)>0 ? esc(item.estimated_minutes)+" min" : "") + '</span>' +
          '<button type="button" class="ft-v2-complete" data-toggle-item="' + esc(item.id) + '" aria-pressed="' + done + '" ' + (blocked && !done ? "disabled" : "") + '>' + (done ? "Completed ✓" : blocked ? "Complete prerequisites first" : pct ? pct+"% in progress" : "Mark complete") + '</button></div></article>';
      }).join("");
      const completed = module.children.filter(item => progress.get(item.id)?.status === "completed").length;
      const total = module.children.length;
      return '<section class="ft-v2-module"><header><span>SECTION ' + String(index+1).padStart(2,"0") + '</span><h3>' + esc(module.title) + '</h3>' +
        '<p>' + esc(module.description || "") + '</p><small>' + completed + ' / ' + total + ' activities complete</small></header>' +
        (childRows || '<p class="ft-v2-empty">No activities in this category.</p>') + '</section>';
    }).join("");
    root.querySelectorAll("[data-toggle-item]").forEach(button => button.addEventListener("click", () => {
      void toggleProgress(button.dataset.toggleItem, button);
    }));
  }

  async function toggleProgress(itemId, button) {
    if (button.disabled) return;
    const current = progress.get(itemId) || {};
    const completed = current.status !== "completed";
    button.disabled = true;
    button.textContent = completed ? "Saving…" : "Updating…";
    const payload = {
      user_id: (await client.auth.getUser()).data.user?.id,
      item_id: itemId,
      status: completed ? "completed" : "not_started",
      progress_percent: completed ? 100 : 0,
      started_at: current.started_at || new Date().toISOString(),
      completed_at: completed ? new Date().toISOString() : null,
      revision: Number(current.revision || 0) + 1,
      updated_at: new Date().toISOString()
    };
    try {
      if (!payload.user_id) throw new Error("Your sign-in has expired. Sign in again to save progress.");
      const {data,error} = await client.from("track_item_progress").upsert(payload,{onConflict:"user_id,item_id"}).select().single();
      if (error) throw error;
      progress.set(itemId,data);
      render();
      window.dispatchEvent(new CustomEvent("followtrack:v2-progress",{detail:{trackId:activeTrackId,itemId,status:data.status}}));
    } catch(error) {
      button.disabled = false;
      button.textContent = "Retry save";
      const note = document.createElement("p");
      note.className = "ft-v2-error";
      note.textContent = error.message || "Progress could not be saved. Try again.";
      button.closest(".ft-v2-item")?.append(note);
    }
  }

  async function open(trackId) {
    activeTrackId = trackId;
    loading = true;
    const home = document.getElementById("trackHomePage");
    if (home) home.hidden = true;
    document.querySelector(".shell")?.classList.remove("track-home-active");
    render();
    try {
      const [{data:track,error:trackError},{data:rows,error:itemsError}] = await Promise.all([
        client.from("learning_tracks").select("id,name,subtitle,description,schema_version").eq("id",trackId).single(),
        client.from("track_items").select("*").eq("track_id",trackId).order("position")
      ]);
      if (trackError) throw trackError;
      if (itemsError) throw itemsError;
      if (Number(track.schema_version) !== 2) throw new Error("This is not a v2 AI curriculum.");
      items = rows || [];
      const itemIds = items.map(item=>item.id);
      const {data:saved,error:progressError} = itemIds.length
        ? await client.from("track_item_progress").select("*").in("item_id",itemIds)
        : {data:[],error:null};
      if (progressError) throw progressError;
      progress = new Map((saved || []).map(row=>[row.item_id,row]));
      setHeading(track);
      loading = false;
      render();
      const footer = document.querySelector(".footer");
      if (footer) footer.textContent = "YOUR LEARNING JOURNEY · PROGRESS SAVES AUTOMATICALLY";
      return true;
    } catch(error) {
      loading = false;
      root.innerHTML = '<div class="ft-v2-error" role="alert">' + esc(error.message || "Could not open this learning journey.") + '</div>';
      return false;
    }
  }

  document.addEventListener("click", event => {
    const openButton = event.target.closest("[data-open-quest]");
    if (openButton && openButton.dataset.ftV2Replay !== "1") {
      event.preventDefault();
      event.stopImmediatePropagation();
      const trackId = openButton.dataset.openQuest;
      void client.from("learning_tracks").select("schema_version").eq("id",trackId).maybeSingle().then(({data,error}) => {
        if (error) throw error;
        if (Number(data?.schema_version) === 2) return open(trackId);
        activeTrackId = null;
        items = [];
        progress = new Map();
        openButton.dataset.ftV2Replay = "1";
        openButton.click();
        delete openButton.dataset.ftV2Replay;
      }).catch(error => {
        console.error("Could not determine the track format:",error);
      });
      return;
    }
    const viewButton = event.target.closest("[data-view]");
    if (viewButton && activeTrackId) {
      const value = viewButton.dataset.view;
      if (["modules","topics","coding","machine","workspace","todo","completed","review"].includes(value)) {
        event.preventDefault();
        event.stopImmediatePropagation();
        activeFilter = value === "topics" ? "topics" : value === "coding" || value === "machine" ? "practice" : value === "workspace" ? "challenges" : value;
        document.querySelectorAll("[data-view]").forEach(button=>button.classList.toggle("active",button===viewButton));
        render();
      }
    }
  }, true);

  window.addEventListener("online", () => {
    if (activeTrackId) void open(activeTrackId);
  });
  window.FollowTrackV2Runtime = Object.freeze({open, isOpen:()=>Boolean(activeTrackId)});
})();