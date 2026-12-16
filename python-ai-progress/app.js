import { createClient } from "https://esm.sh/@supabase/supabase-js@2.95.0";

const SUPABASE_URL = "https://fhgnnmaftduhmojcehfc.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_xf-ijbxauWk7AScki6madw_4vD_xUZu";
const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
const $ = (id) => document.getElementById(id);
const safeDate = (value) => value ? new Date(value + (String(value).length === 10 ? "T12:00:00" : "")) : null;
const fmtDate = (value, options={day:"2-digit",month:"short",year:"numeric"}) => {
  const d=safeDate(value); return d ? new Intl.DateTimeFormat("en-IN",options).format(d) : "Date pending";
};
const fmtHours = (minutes) => {
  const hrs=minutes/60; return hrs.toLocaleString("en-IN",{maximumFractionDigits:1})+"h";
};
const esc = (value) => String(value ?? "").replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function toast(message) {
  const node=$("toast"); node.textContent=message; node.classList.add("show");
  clearTimeout(toast.timer); toast.timer=setTimeout(()=>node.classList.remove("show"),3200);
}
function shareText(percent, completed, total, hours, url) {
  const handle = "Dikshant";
  return `Building from software engineer to Applied AI Engineer. ${completed}/${total} topics complete (${percent}%), ${hours} focused hours logged. Sharing the work, not just the goals. — ${handle} ${url}`;
}
function buildPhaseData(topics) {
  const map=new Map();
  for(const topic of topics){
    const phase=topic.phase||"Other";
    if(!map.has(phase))map.set(phase,{name:phase,total:0,completed:0,inProgress:0});
    const row=map.get(phase);row.total++;
    const status=String(topic.status||"").toLowerCase();
    if(status==="done"||status==="complete")row.completed++;
    else if(status==="in progress")row.inProgress++;
  }
  return [...map.values()];
}
function renderPhases(topics) {
  const data=buildPhaseData(topics);
  $("phase-count").innerHTML=`${data.length} <small>phases</small>`;
  $("phase-summary").textContent=`${topics.filter(t=>["done","complete"].includes(String(t.status).toLowerCase())).length} / ${topics.length} COMPLETED`;
  $("phase-list").innerHTML=data.map((p,i)=>{
    const percent=p.total?Math.round(p.completed/p.total*100):0;
    const short=p.name.replace(/^\d+\s*[-—]\s*/,"");
    return `<div class="phase-row">
      <div class="phase-name">${esc(short)}<small>PHASE ${String(i+1).padStart(2,"0")} · ${p.total} TOPICS</small></div>
      <div class="bar-track"><div class="bar-fill" style="width:${percent}%"></div></div>
      <div class="phase-numbers"><strong>${p.completed}</strong> / ${p.total}</div>
    </div>`;
  }).join("") || '<div class="empty-state">Topic progress will appear after the first Notion sync.</div>';
}
function renderWeeks(weeks) {
  $("roadmap-status").textContent=`${weeks.length} WEEKLY TARGETS`;
  const today=new Date();today.setHours(0,0,0,0);
  const weekCards=weeks.map((w,i)=>{
    const status=String(w.status||"Not started").toLowerCase();
    const done=["done","complete"].includes(status),active=status==="in progress";
    const dates=esc(w.dates_text||"Dates to be confirmed");
    return `<article class="week-card ${active?"current":""}">
      <div class="week-card-top"><span class="week-no">WEEK ${String(w.week_no).padStart(2,"0")}</span><span class="status-pill ${done?"done":active?"progress":""}">${done?"Complete":active?"In progress":"Planned"}</span></div>
      <h3>${esc(w.title.replace(/^Week\s*\d+\s*[—-]\s*/i,""))}</h3>
      <div class="week-date">${dates}</div>
      <p class="week-focus">${esc(w.focus||"")}</p>
      <div class="week-deliverable"><small>DELIVERABLE</small><p>${esc(w.deliverable||"")}</p></div>
      <div class="week-gate"><small>EXIT GATE</small><p>${esc(w.exit_gate||"")}</p></div>
    </article>`;
  });
  $("roadmap-grid").innerHTML=weekCards.join("")||'<div class="empty-state">Roadmap will appear after Notion sync.</div>';
  $("week-count").textContent=`${weeks.length}-week programme`;
}
function renderProjects(projects) {
  const done=projects.filter(p=>["complete","done","shipped"].includes(String(p.status).toLowerCase())).length;
  $("projects-count").innerHTML=`${done} <small>/ ${projects.length}</small>`;
  $("project-summary").textContent=`${done} / ${projects.length} SHIPPED`;
  $("project-grid").innerHTML=projects.map((p,i)=>{
    const status=String(p.status||"Not started").toLowerCase();
    const complete=["complete","done","shipped"].includes(status),active=status==="in progress";
    const links=[];
    if(p.github_url)links.push(`<a href="${esc(p.github_url)}" target="_blank" rel="noopener">GITHUB ↗</a>`);
    if(p.demo_url)links.push(`<a href="${esc(p.demo_url)}" target="_blank" rel="noopener">LIVE DEMO ↗</a>`);
    return `<article class="project-card">
      <div class="project-top"><span class="project-index">PROJECT ${String(i+1).padStart(2,"0")}</span><span class="status-pill ${complete?"done":active?"progress":""}">${complete?"Shipped":active?"Building":"Planned"}</span></div>
      <div class="workstream">${esc(p.workstream||"Portfolio")}</div>
      <h3>${esc(p.title)}</h3>
      <p class="criteria">${esc(p.acceptance_criteria||"Acceptance criteria are being prepared.")}</p>
      <div class="week-date">${fmtDate(p.start_date,{day:"2-digit",month:"short"})} — ${fmtDate(p.target_date,{day:"2-digit",month:"short",year:"numeric"})}</div>
      <div class="project-links">${links.length?links.join(""):'<span class="mono muted">REPOSITORY / DEMO WILL BE ADDED WHEN READY</span>'}</div>
    </article>`;
  }).join("")||'<div class="empty-state">Portfolio projects will appear after Notion sync.</div>';
}
function renderJournal(sessions) {
  const total=sessions.reduce((sum,s)=>sum+Number(s.duration_minutes||0),0);
  const now=new Date(), start=new Date(now);start.setDate(now.getDate()-((now.getDay()+6)%7));start.setHours(0,0,0,0);
  const weekTotal=sessions.filter(s=>safeDate(s.session_date)>=start).reduce((sum,s)=>sum+Number(s.duration_minutes||0),0);
  $("hours-logged").innerHTML=`${(total/60).toLocaleString("en-IN",{maximumFractionDigits:1})} <small>hrs</small>`;
  $("week-hours").textContent=`${(weekTotal/60).toLocaleString("en-IN",{maximumFractionDigits:1})} hrs this week`;
  $("journal-total").textContent=fmtHours(total);
  $("journal-list").innerHTML=sessions.length?sessions.slice(0,12).map(s=>`
    <div class="journal-item">
      <div class="journal-date">${fmtDate(s.session_date,{day:"2-digit",month:"short",year:"numeric"})}</div>
      <div class="journal-area">${esc(s.title||s.area||"Study session")}<small>${esc(s.area||"General")}</small></div>
      <div class="journal-duration">${fmtHours(Number(s.duration_minutes||0))}</div>
    </div>`).join(""):'<div class="empty-state">No public study sessions yet. Log one from the admin page when you finish a session.</div>';
}
async function load() {
  const shareQ=supabase.from("py_progress_share").select("*").eq("share_slug","python-ai-engineer").eq("is_public",true).maybeSingle();
  const topicsQ=supabase.from("py_progress_topics").select("topic_no,title,phase,status,study_date,sprint_week,estimated_minutes,practice_minutes,quiz_score,practice_done,revision_needed,completed_at").eq("is_archived",false).order("topic_no");
  const weeksQ=supabase.from("py_progress_weeks").select("week_no,title,dates_text,focus,deliverable,exit_gate,study_hours_target,status").order("week_no");
  const projectsQ=supabase.from("py_progress_projects").select("title,workstream,start_date,target_date,estimated_hours,status,github_url,demo_url,acceptance_criteria,readme_done").order("start_date");
  const sessionsQ=supabase.from("py_progress_sessions").select("session_date,duration_minutes,area,title,is_public").eq("is_public",true).order("session_date",{ascending:false}).limit(100);
  const [shareR,topicsR,weeksR,projectsR,sessionsR]=await Promise.all([shareQ,topicsQ,weeksQ,projectsQ,sessionsQ]);
  for(const r of [shareR,topicsR,weeksR,projectsR,sessionsR])if(r.error)throw r.error;
  const share=shareR.data,topics=topicsR.data||[],weeks=weeksR.data||[],projects=projectsR.data||[],sessions=sessionsR.data||[];
  if(!share)throw new Error("The public learning page is currently private or unavailable.");
  $("display-name").textContent=share.display_name||"Learner";
  $("headline").textContent=share.headline||"Learning in public.";
  $("total-topics").textContent=share.total_topics||topics.length;
  $("date-range").textContent=`${fmtDate(share.start_date,{day:"2-digit",month:"short",year:"numeric"}).toUpperCase()} — ${fmtDate(share.target_date,{day:"2-digit",month:"short",year:"numeric"}).toUpperCase()}`;
  const completed=topics.filter(t=>["done","complete"].includes(String(t.status).toLowerCase())).length;
  const percent=topics.length?Math.round(completed/(share.total_topics||topics.length)*100):0;
  $("completed-topics").textContent=completed;
  $("overall-percent").textContent=percent+"%";
  $("progress-ring").style.setProperty("--progress",(percent*3.6)+"deg");
  $("last-synced").textContent=share.last_synced_at?fmtDate(share.last_synced_at,{day:"2-digit",month:"short"})+" "+new Date(share.last_synced_at).toLocaleTimeString("en-IN",{hour:"2-digit",minute:"2-digit"}):"Not synced yet";
  $("footer-updated").textContent=share.last_synced_at?"Notion synced "+fmtDate(share.last_synced_at):"Waiting for first Notion sync";
  renderWeeks(weeks);renderPhases(topics);renderProjects(projects);renderJournal(sessions);
  $("share-x").onclick=()=>{
    const text=shareText(percent,completed,share.total_topics||topics.length,(sessions.reduce((n,s)=>n+Number(s.duration_minutes||0),0)/60).toFixed(1),window.location.href);
    window.open("https://twitter.com/intent/tweet?text="+encodeURIComponent(text),"x-share","noopener,noreferrer,width=650,height=500");
  };
  $("download-card").onclick=()=>downloadCard(share,percent,completed,topics.length,sessions);
}
function downloadCard(share,percent,completed,total,sessions) {
  const c=document.createElement("canvas");c.width=1200;c.height=630;const ctx=c.getContext("2d");
  const grad=ctx.createLinearGradient(0,0,1200,630);grad.addColorStop(0,"#07111f");grad.addColorStop(1,"#15344a");ctx.fillStyle=grad;ctx.fillRect(0,0,1200,630);
  ctx.strokeStyle="rgba(130,190,220,.18)";ctx.lineWidth=2;ctx.strokeRect(30,30,1140,570);
  ctx.fillStyle="#5ce1d1";ctx.font="500 20px 'DM Mono',monospace";ctx.fillText("PUBLIC BUILD LOG  /  PYTHON → APPLIED AI",82,105);
  ctx.fillStyle="#e8f0f8";ctx.font="800 58px Manrope,sans-serif";ctx.fillText("Building intelligence.",82,210);
  ctx.fillStyle="#95abc0";ctx.font="400 25px Manrope,sans-serif";ctx.fillText("A 24-week journey from software engineering to Applied AI.",82,260);
  ctx.fillStyle="#73e3d3";ctx.font="800 105px Manrope,sans-serif";ctx.fillText(percent+"%",82,425);
  ctx.fillStyle="#e8f0f8";ctx.font="700 29px Manrope,sans-serif";ctx.fillText(completed+" / "+(share.total_topics||total)+" topics completed",400,380);
  ctx.fillStyle="#95abc0";ctx.font="22px Manrope,sans-serif";ctx.fillText("4 hours/day  ·  6 days/week  ·  Practice-first",400,425);
  ctx.fillStyle="#5ce1d1";ctx.font="500 20px 'DM Mono',monospace";ctx.fillText(window.location.host,82,535);
  ctx.fillStyle="#95abc0";ctx.font="18px Manrope,sans-serif";ctx.fillText(share.display_name||"Learner",950,535);
  const link=document.createElement("a");link.download="python-ai-progress.png";link.href=c.toDataURL("image/png");link.click();toast("Progress card saved.");
}
load().catch(error=>{console.error(error);toast("Progress could not load: "+error.message);$("roadmap-status").textContent="Sync not available";$("phase-list").innerHTML='<div class="empty-state">Connect the Notion integration in the admin page to populate your live progress.</div>';});
