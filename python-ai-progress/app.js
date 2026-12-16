import { createClient } from "https://esm.sh/@supabase/supabase-js@2.95.0";

// Public, read-only client. No sign-in or sign-up is required for this page.
const SUPABASE_URL = "https://fhgnnmaftduhmojcehfc.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_xf-ijbxauWk7AScki6madw_4vD_xUZu";
const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false }
});

const $ = (id) => document.getElementById(id);
const todayISO = () => {
  const d = new Date();
  const pad = n => String(n).padStart(2, "0");
  return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate());
};
const asDate = value => value ? new Date(String(value).slice(0, 10) + "T12:00:00") : null;
const fmtDate = (value, options = { day: "2-digit", month: "short", year: "numeric" }) => {
  const date = asDate(value);
  return date && !Number.isNaN(date.getTime())
    ? new Intl.DateTimeFormat("en-IN", options).format(date)
    : "Not recorded";
};
const esc = value => String(value ?? "").replace(/[&<>"']/g, char => ({
  "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
}[char]));
const isComplete = status => ["done", "complete", "shipped"].includes(String(status || "").toLowerCase());

function showMessage(message) {
  const node = $("toast");
  if (!node) return;
  node.textContent = message;
  node.classList.add("show");
  clearTimeout(showMessage.timer);
  showMessage.timer = setTimeout(() => node.classList.remove("show"), 3000);
}

function targetVsActual(item, today = todayISO()) {
  const target = item.target_date || item.study_date || null;
  const actual = item.completed_on || (item.completed_at ? String(item.completed_at).slice(0, 10) : null);

  if (isComplete(item.status)) {
    if (!target || !actual) {
      return { type: "unknown", label: "Date missing", target, actual, delta: null };
    }
    const delta = Math.round((asDate(target).getTime() - asDate(actual).getTime()) / 86400000);
    if (delta > 0) return { type: "early", label: `${delta}d early`, target, actual, delta };
    if (delta < 0) return { type: "late", label: `${Math.abs(delta)}d late`, target, actual, delta };
    return { type: "ontime", label: "On target", target, actual, delta: 0 };
  }

  if (target && target < today) {
    return { type: "overdue", label: "Past target", target, actual: null, delta: null };
  }
  return { type: "planned", label: "Planned", target, actual: null, delta: null };
}

function renderPhaseProgress(topics) {
  const phaseMap = new Map();
  for (const topic of topics) {
    const phase = topic.phase || "Other";
    if (!phaseMap.has(phase)) {
      phaseMap.set(phase, { name: phase, total: 0, completed: 0, inProgress: 0 });
    }
    const row = phaseMap.get(phase);
    row.total += 1;
    if (isComplete(topic.status)) row.completed += 1;
    else if (String(topic.status || "").toLowerCase() === "in progress") row.inProgress += 1;
  }

  const phases = [...phaseMap.values()];
  $("phase-count").innerHTML = `${phases.length} <small>phases</small>`;
  $("phase-summary").textContent = `${topics.filter(t => isComplete(t.status)).length} / ${topics.length} COMPLETED`;

  $("phase-list").innerHTML = phases.map((phase, index) => {
    const percent = phase.total ? Math.round(phase.completed / phase.total * 100) : 0;
    const shortName = phase.name.replace(/^\d+\s*[-—]\s*/, "");
    return `<div class="phase-row">
      <div class="phase-name">${esc(shortName)}
        <small>PHASE ${String(index + 1).padStart(2, "0")} · ${phase.total} TOPICS</small>
      </div>
      <div class="bar-track"><div class="bar-fill" style="width:${percent}%"></div></div>
      <div class="phase-numbers"><strong>${phase.completed}</strong> / ${phase.total}</div>
    </div>`;
  }).join("") || '<div class="empty-state">No topic data has been synced from Notion yet.</div>';
}

function renderSchedule(topics, projects) {
  const all = [
    ...topics.map(topic => ({ ...topic, kind: "TOPIC", name: topic.title, phaseName: topic.phase })),
    ...projects.map(project => ({ ...project, kind: "PROJECT", name: project.title, phaseName: project.workstream }))
  ];

  const completed = all.filter(item => isComplete(item.status));
  const evaluated = completed.map(item => ({ item, result: targetVsActual(item) }));
  const early = evaluated.filter(entry => entry.result.type === "early").length;
  const ontime = evaluated.filter(entry => entry.result.type === "ontime").length;
  const late = evaluated.filter(entry => entry.result.type === "late").length;
  const overdue = all.filter(item => !isComplete(item.status) && targetVsActual(item).type === "overdue").length;

  $("early-count").textContent = early;
  $("ontime-count").textContent = ontime;
  $("late-count").textContent = late;
  $("overdue-count").textContent = overdue;
  $("schedule-summary").textContent = completed.length
    ? `${early + ontime + late} / ${completed.length} COMPLETED WITH DATES`
    : "WAITING FOR FIRST COMPLETION";

  const recent = [
    ...evaluated.map(entry => ({ ...entry, sortDate: entry.result.actual || entry.result.target || "" })),
    ...all
      .filter(item => !isComplete(item.status) && targetVsActual(item).type === "overdue")
      .map(item => ({ item, result: targetVsActual(item), sortDate: item.target_date || item.study_date || "" }))
  ].sort((a, b) => b.sortDate.localeCompare(a.sortDate)).slice(0, 14);

  $("schedule-table").innerHTML = recent.length
    ? recent.map(({ item, result }) => {
        const estimated = item.completion_date_source === "last-edited-estimate";
        const actualCell = result.actual
          ? `${fmtDate(result.actual)}${estimated ? '<span class="schedule-estimate">Estimated from last Notion edit</span>' : ""}`
          : "—";
        return `<div class="schedule-row">
          <div class="schedule-item">${esc(item.name)}
            <small>${item.kind} · ${esc(item.phaseName || "")}</small>
          </div>
          <div class="schedule-date"><span class="section-kicker">TARGET</span><br>${fmtDate(result.target)}</div>
          <div class="schedule-date"><span class="section-kicker">ACTUAL</span><br>${actualCell}</div>
          <div><span class="schedule-result ${result.type}">${esc(result.label)}</span></div>
        </div>`;
      }).join("")
    : '<div class="empty-state">Completed work will appear here after it is marked Done in Notion.</div>';
}

function renderRoadmap(weeks) {
  $("roadmap-status").textContent = `${weeks.length} WEEKLY MILESTONES`;
  $("week-count").textContent = `${weeks.length}-week programme`;

  $("roadmap-grid").innerHTML = weeks.map(week => {
    const status = String(week.status || "Not started").toLowerCase();
    const done = ["done", "complete"].includes(status);
    const active = status === "in progress";
    return `<article class="week-card ${active ? "current" : ""}">
      <div class="week-card-top">
        <span class="week-no">WEEK ${String(week.week_no).padStart(2, "0")}</span>
        <span class="status-pill ${done ? "done" : active ? "progress" : ""}">${done ? "Complete" : active ? "In progress" : "Planned"}</span>
      </div>
      <h3>${esc(week.title.replace(/^Week\s*\d+\s*[—-]\s*/i, ""))}</h3>
      <div class="week-date">${esc(week.dates_text || "Dates pending")}</div>
      <p class="week-focus">${esc(week.focus || "")}</p>
      <div class="week-deliverable"><small>DELIVERABLE</small><p>${esc(week.deliverable || "")}</p></div>
      <div class="week-gate"><small>EXIT GATE</small><p>${esc(week.exit_gate || "")}</p></div>
    </article>`;
  }).join("") || '<div class="empty-state">The roadmap will appear after the first Notion sync.</div>';
}

function renderProjects(projects) {
  const done = projects.filter(project => isComplete(project.status)).length;
  $("projects-count").innerHTML = `${done} <small>/ ${projects.length}</small>`;
  $("project-summary").textContent = `${done} / ${projects.length} COMPLETE`;

  $("project-grid").innerHTML = projects.map((project, index) => {
    const status = String(project.status || "Not started").toLowerCase();
    const complete = isComplete(status);
    const active = status === "in progress" || status === "review";
    const timing = targetVsActual(project);
    const timingText = complete
      ? (timing.actual ? `Completed ${fmtDate(timing.actual)} · ${timing.label}` : "Completed · actual date missing")
      : `Target: ${fmtDate(project.target_date)}`;
    const links = [];
    if (project.github_url) links.push(`<a href="${esc(project.github_url)}" target="_blank" rel="noopener">GITHUB ↗</a>`);
    if (project.demo_url) links.push(`<a href="${esc(project.demo_url)}" target="_blank" rel="noopener">LIVE DEMO ↗</a>`);

    return `<article class="project-card">
      <div class="project-top">
        <span class="project-index">PROJECT ${String(index + 1).padStart(2, "0")}</span>
        <span class="status-pill ${complete ? "done" : active ? "progress" : ""}">${complete ? "Complete" : active ? "Building" : "Planned"}</span>
      </div>
      <div class="workstream">${esc(project.workstream || "Portfolio")}</div>
      <h3>${esc(project.title)}</h3>
      <p class="criteria">${esc(project.acceptance_criteria || "Acceptance criteria will be added.")}</p>
      <div class="week-date">${fmtDate(project.start_date, { day: "2-digit", month: "short" })} — ${fmtDate(project.target_date)}</div>
      <div class="project-timing"><span>${esc(timingText)}</span>${project.completion_date_source === "last-edited-estimate" ? '<small class="schedule-estimate">Estimated from last Notion edit</small>' : ""}</div>
      <div class="project-links">${links.length ? links.join("") : '<span class="mono muted">REPOSITORY / DEMO WILL APPEAR WHEN READY</span>'}</div>
    </article>`;
  }).join("") || '<div class="empty-state">Projects will appear after the first Notion sync.</div>';
}

function shareOnX(share, topics, projects) {
  const total = Number(share.total_topics) || topics.length;
  const completed = topics.filter(topic => isComplete(topic.status)).length;
  const percent = total ? Math.round(completed / total * 100) : 0;
  const shipped = projects.filter(project => isComplete(project.status)).length;
  const url = window.location.href;
  const text = `My Python → Applied AI build log: ${completed}/${total} topics (${percent}%), ${shipped}/${projects.length} portfolio projects complete. Tracking the work against the original dates — early, on time or late. ${url}`;
  window.open("https://twitter.com/intent/tweet?text=" + encodeURIComponent(text), "x-share", "noopener,noreferrer,width=650,height=520");
}

function downloadProgressCard(share, topics, projects) {
  const total = Number(share.total_topics) || topics.length;
  const completed = topics.filter(topic => isComplete(topic.status)).length;
  const percent = total ? Math.round(completed / total * 100) : 0;
  const shipped = projects.filter(project => isComplete(project.status)).length;
  const canvas = document.createElement("canvas");
  canvas.width = 1200;
  canvas.height = 630;
  const context = canvas.getContext("2d");
  const gradient = context.createLinearGradient(0, 0, 1200, 630);
  gradient.addColorStop(0, "#07111f");
  gradient.addColorStop(1, "#15344a");
  context.fillStyle = gradient;
  context.fillRect(0, 0, 1200, 630);
  context.strokeStyle = "rgba(130,190,220,.18)";
  context.lineWidth = 2;
  context.strokeRect(30, 30, 1140, 570);

  context.fillStyle = "#5ce1d1";
  context.font = "500 20px 'DM Mono',monospace";
  context.fillText("PUBLIC BUILD LOG  /  PYTHON → APPLIED AI", 82, 105);
  context.fillStyle = "#e8f0f8";
  context.font = "800 58px Manrope,sans-serif";
  context.fillText("Building intelligence.", 82, 210);
  context.fillStyle = "#95abc0";
  context.font = "400 25px Manrope,sans-serif";
  context.fillText("A 28-week journey from software engineering to Applied AI.", 82, 260);
  context.fillStyle = "#73e3d3";
  context.font = "800 105px Manrope,sans-serif";
  context.fillText(percent + "%", 82, 425);
  context.fillStyle = "#e8f0f8";
  context.font = "700 29px Manrope,sans-serif";
  context.fillText(completed + " / " + total + " topics completed", 400, 380);
  context.fillStyle = "#95abc0";
  context.font = "22px Manrope,sans-serif";
  context.fillText(shipped + " / " + projects.length + " portfolio projects completed", 400, 425);
  context.fillStyle = "#5ce1d1";
  context.font = "500 20px 'DM Mono',monospace";
  context.fillText(window.location.host, 82, 535);
  context.fillStyle = "#95abc0";
  context.font = "18px Manrope,sans-serif";
  context.fillText(share.display_name || "Learner", 950, 535);

  const link = document.createElement("a");
  link.download = "python-ai-progress.png";
  link.href = canvas.toDataURL("image/png");
  link.click();
  showMessage("Progress card saved.");
}

async function loadProgress({ quiet = false } = {}) {
  const shareQuery = supabase.from("py_progress_share")
    .select("share_slug,display_name,headline,start_date,target_date,weekly_hours_target,study_days_per_week,total_topics,programme_weeks,x_handle,is_public,last_synced_at")
    .eq("share_slug", "python-ai-engineer")
    .eq("is_public", true)
    .maybeSingle();

  const topicQuery = supabase.from("py_progress_topics")
    .select("topic_no,title,phase,status,study_date,target_date,completed_on,completion_date_source,sprint_week,estimated_minutes,practice_minutes,quiz_score,practice_done,revision_needed,completed_at,is_archived")
    .eq("is_archived", false)
    .order("topic_no");

  // RLS already filters archived weeks and projects, so no extra archive column is selected.
  const weekQuery = supabase.from("py_progress_weeks")
    .select("week_no,title,dates_text,focus,deliverable,exit_gate,study_hours_target,status")
    .order("week_no");

  const projectQuery = supabase.from("py_progress_projects")
    .select("title,workstream,start_date,target_date,completed_on,completion_date_source,estimated_hours,status,github_url,demo_url,acceptance_criteria,readme_done")
    .order("start_date");

  const [shareResult, topicResult, weekResult, projectResult] = await Promise.all([
    shareQuery, topicQuery, weekQuery, projectQuery
  ]);
  for (const result of [shareResult, topicResult, weekResult, projectResult]) {
    if (result.error) throw result.error;
  }

  const share = shareResult.data;
  const topics = topicResult.data || [];
  const weeks = weekResult.data || [];
  const projects = projectResult.data || [];
  if (!share) throw new Error("This progress page is not currently public.");

  const total = Number(share.total_topics) || topics.length;
  const completed = topics.filter(topic => isComplete(topic.status)).length;
  const percent = total ? Math.round(completed / total * 100) : 0;
  const plannedHours = Number(share.weekly_hours_target || 24) * Number(share.programme_weeks || 28);

  $("display-name").textContent = share.display_name || "Learner";
  $("headline").textContent = share.headline || "Learning in public.";
  $("total-topics").textContent = total;
  $("date-range").textContent = `${fmtDate(share.start_date).toUpperCase()} — ${fmtDate(share.target_date).toUpperCase()}`;
  $("total-hours").innerHTML = `${plannedHours} <small>hrs</small>`;
  $("completed-topics").textContent = completed;
  $("overall-percent").textContent = percent + "%";
  $("progress-ring").style.setProperty("--progress", (percent * 3.6) + "deg");
  $("last-synced").textContent = share.last_synced_at
    ? fmtDate(share.last_synced_at, { day: "2-digit", month: "short" }) + " " +
      new Date(share.last_synced_at).toLocaleTimeString("en-IN", { hour: "2-digit", minute: "2-digit" })
    : "Waiting for first sync";
  $("footer-updated").textContent = share.last_synced_at
    ? "Notion snapshot: " + new Date(share.last_synced_at).toLocaleString("en-IN")
    : "Waiting for initial snapshot";

  renderPhaseProgress(topics);
  renderSchedule(topics, projects);
  renderRoadmap(weeks);
  renderProjects(projects);

  const shareAction = () => shareOnX(share, topics, projects);
  $("share-x").onclick = shareAction;
  $("share-x-main").onclick = shareAction;
  $("download-card").onclick = () => downloadProgressCard(share, topics, projects);

  if (!quiet) document.title = (share.display_name || "Learning") + " | Python to Applied AI Progress";
}

loadProgress().catch(error => {
  console.error("Could not load public progress:", error);
  showMessage("Progress could not load: " + error.message);
  $("roadmap-status").textContent = "Waiting for Notion sync";
  $("phase-list").innerHTML = '<div class="empty-state">Progress data will appear after the Notion integration completes its first sync.</div>';
});

setInterval(() => {
  loadProgress({ quiet: true }).catch(error => console.warn("Background progress refresh failed:", error));
}, 60000);

document.addEventListener("visibilitychange", () => {
  if (!document.hidden) {
    loadProgress({ quiet: true }).catch(error => console.warn("Progress refresh failed:", error));
  }
});
