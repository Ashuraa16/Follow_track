(() => {
"use strict";
const client=window.FollowTrackSupabase?.client,root=document.getElementById("moduleList");if(!client||!root)return;
let activeTrackId=null,activeUserId=null,items=[],progress=new Map(),activeFilter="all",loading=false,syncMessage="";
const collapsedSections=new Set();
const esc=v=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const pretty=v=>String(v||"activity").replace(/([a-z0-9])([A-Z])/g,"$1 $2").replace(/[_-]+/g," ").replace(/\b\w/g,c=>c.toUpperCase());
const isModule=x=>x.item_type==="module"&&!x.parent_item_id,isSection=x=>x.item_type==="section",isTopic=x=>!["module","section"].includes(x.item_type);
const pct=r=>r?.status==="completed"?100:Math.max(0,Math.min(100,Number(r?.progress_percent||0)));
const keyMap=()=>new Map(items.map(x=>[x.item_key,x]));
const queueKey=()=>"followtrack:v3:pending:"+activeUserId+":"+activeTrackId;
function queueRead(){try{const x=JSON.parse(localStorage.getItem(queueKey())||"[]");return Array.isArray(x)?x:[]}catch{return[]}}
function queueWrite(x){try{localStorage.setItem(queueKey(),JSON.stringify(x));return true}catch{syncMessage="This device cannot store offline changes. Reconnect before updating progress.";return false}}
function setHeading(track){
 const h=document.getElementById("welcomeHeading"),d=document.getElementById("welcomeDescription");
 if(h)h.innerHTML="Master <span>"+esc(track.name||"Your learning track")+"</span>";
 if(d)d.textContent=track.description||track.subtitle||"Your AI-generated learning journey.";
 document.title=(track.name||"Learning track")+" · Follow Track";
 let panel=document.getElementById("ft-v3-track-resources");
 if(!panel&&d){panel=document.createElement("div");panel.id="ft-v3-track-resources";panel.className="ft-v2-track-resources";d.after(panel)}
 const meta=track.curriculum_metadata||{},exams=Array.isArray(meta.track?.examTargets)?meta.track.examTargets:[],resources=Array.isArray(meta.globalResources)?meta.globalResources:[];
 const examHtml=exams.map(x=>{const link=typeof x.officialUrl==="string"&&/^https:\/\//i.test(x.officialUrl)?'<a href="'+esc(x.officialUrl)+'" target="_blank" rel="noopener noreferrer">'+esc(x.name||"Official exam information")+'</a>':'<span>'+esc(x.name||"Exam information")+(x.notes?" — "+esc(x.notes):"")+'</span>';const trust=x.verification==="verified"?"":'<small class="ft-v3-link-trust">Unverified link · check current details</small>';return '<li>'+link+trust+'</li>'}).join("");
 const resourceHtml=resources.filter(x=>x&&typeof x.url==="string"&&/^https:\/\//i.test(x.url)).map(x=>'<li><a href="'+esc(x.url)+'" target="_blank" rel="noopener noreferrer">'+esc(x.title||x.provider||"Open resource")+'</a>'+(x.verification==="verified"?"":'<small class="ft-v3-link-trust">Unverified link</small>')+'</li>').join("");
 if(panel){panel.innerHTML=(examHtml?'<div><strong>Exam & certification links</strong><ul>'+examHtml+'</ul></div>':"")+(resourceHtml?'<div><strong>Recommended resources</strong><ul>'+resourceHtml+'</ul></div>':"");panel.hidden=!examHtml&&!resourceHtml}
}
function group(){
 const rows=items.slice().sort((a,b)=>Number(a.position)-Number(b.position));
 return rows.filter(isModule).map(m=>{const children=rows.filter(x=>x.parent_item_id===m.id),sections=children.filter(isSection);return {...m,sections:sections.length?sections.map(s=>({...s,topics:rows.filter(t=>t.parent_item_id===s.id&&isTopic(t))})):[{id:"legacy-"+m.id,title:"Learning activities",position:0,legacy:true,topics:children.filter(isTopic)}]}});
}
function done(x){if(!x)return false;if(isTopic(x))return progress.get(x.id)?.status==="completed";const req=items.filter(y=>y.parent_item_id===x.id&&y.is_required!==false);return req.every(done)}
function blocked(x){const m=keyMap();return(Array.isArray(x.dependencies)?x.dependencies:[]).some(k=>{const d=m.get(String(k));return d&&!done(d)})}
function matches(x){if(!isTopic(x))return false;if(activeFilter==="all")return true;const s=progress.get(x.id)||{},t=String(x.item_type||"").toLowerCase();if(activeFilter==="todo")return s.status!=="completed";if(activeFilter==="completed")return s.status==="completed";if(activeFilter==="review")return ["review","needs_review"].includes(String(s.status||"").toLowerCase())||(Number(s.progress_percent||0)>0&&s.status!=="completed");if(activeFilter==="topics")return ["lesson","concept","reading","video"].includes(t);if(activeFilter==="practice")return ["exercise","drill","coding_task","research_task","field_practice","simulation"].includes(t);if(activeFilter==="challenges")return ["project","quiz","checkpoint","review"].includes(t);return true}
function renderContentValue(value){
 if(value===null||value===undefined)return "";
 if(Array.isArray(value))return '<ul>'+value.map(item=>"<li>"+renderContentValue(item)+"</li>").join("")+"</ul>";
 if(value&&typeof value==="object")return '<div class="ft-v2-content-object">'+Object.entries(value).map(([key,item])=>'<div><strong>'+esc(pretty(key))+"</strong>"+renderContentValue(item)+"</div>").join("")+"</div>";
 if(typeof value==="string")return "<p>"+esc(value)+"</p>";
 return "<p>"+esc(String(value))+"</p>";
}
function contentBlock(title,value,ordered=false){
 if(value===null||value===undefined||value===""||(Array.isArray(value)&&!value.length)||(value&&typeof value==="object"&&!Array.isArray(value)&&!Object.keys(value).length))return "";
 if(Array.isArray(value))return '<div class="ft-v2-details"><strong>'+esc(title)+'</strong><'+(ordered?"ol":"ul")+'>'+value.map(item=>"<li>"+renderContentValue(item)+"</li>").join("")+"</"+(ordered?"ol":"ul")+"></div>";
 return '<div class="ft-v2-details"><strong>'+esc(title)+"</strong>"+renderContentValue(value)+"</div>";
}
function topicHtml(x,lock){
 const s=progress.get(x.id)||{},complete=s.status==="completed",c=x.content&&typeof x.content==="object"?x.content:{},criteria=Array.isArray(x.completion_criteria)?x.completion_criteria:[],resources=Array.isArray(x.resources)?x.resources.filter(r=>r&&typeof r.url==="string"&&/^https:\/\//i.test(r.url)):[];
 let more="";
 if(c.learningObjectives)more+=contentBlock("What you will learn",c.learningObjectives);
 if(c.keyIdeas)more+=contentBlock("Key ideas",c.keyIdeas);
 if(c.explanation)more+='<div class="ft-v2-instructions">'+esc(c.explanation)+"</div>";
 if(c.instructions)more+='<div class="ft-v2-instructions">'+esc(c.instructions)+"</div>";
 if(c.workedExamples)more+=contentBlock("Worked examples",c.workedExamples);
 if(c.commonMistakes)more+=contentBlock("Common mistakes",c.commonMistakes);
 if(c.steps)more+=contentBlock("Step-by-step guide",c.steps,true);
 if(c.requirements)more+=contentBlock("Requirements",c.requirements);
 if(c.practice)more+=contentBlock("Practice",c.practice);
 if(c.reflectionPrompts)more+=contentBlock("Reflection",c.reflectionPrompts);
 if(c.materials)more+=contentBlock("Materials and tools",c.materials);
 if(c.edgeCases)more+=contentBlock("Edge cases to consider",c.edgeCases);
 if(c.tests)more+=contentBlock("How to test your work",c.tests);
 if(c.expectedOutput)more+=contentBlock("Expected output",c.expectedOutput);
 if(c.question)more+=contentBlock("Question",c.question);
 if(c.options)more+=contentBlock("Answer options",c.options);
 if(c.searchSuggestions)more+=contentBlock("Suggested searches",c.searchSuggestions);
 if(c.answerExplanation)more+='<details class="ft-v2-details"><summary>Answer explanation</summary>'+renderContentValue(c.answerExplanation)+"</details>";
 if(c.correctAnswer)more+='<details class="ft-v2-details"><summary>Reveal answer</summary>'+renderContentValue(c.correctAnswer)+"</details>";
 if(c.starterCode||c.codeExample)more+='<details class="ft-v2-details"><summary>Code example</summary><pre class="ft-v2-code"><code>'+esc(c.starterCode||c.codeExample)+"</code></pre></details>";
 if(criteria.length)more+='<details class="ft-v2-details"><summary>Completion criteria</summary><ul>'+criteria.map(v=>"<li>"+esc(v)+"</li>").join("")+"</ul></details>";
 if(resources.length)more+='<div class="ft-v2-resources">'+resources.map(r=>'<a href="'+esc(r.url)+'" target="_blank" rel="noopener noreferrer">'+esc(r.title||r.provider||"Open resource")+"</a>"+(r.verification==="verified"?"":'<small class="ft-v3-link-trust">Unverified link</small>')).join("")+"</div>";
 return '<article class="ft-v2-item '+(complete?"is-complete":"")+'" data-item-id="'+esc(x.id)+'"><div class="ft-v2-item-main"><span class="ft-v2-item-type">'+esc(pretty(x.item_type))+"</span><h4>"+esc(x.title)+"</h4><p>"+esc(x.description||"")+"</p>"+more+'</div><div class="ft-v2-item-actions"><span>'+(Number(x.estimated_minutes)>0?esc(x.estimated_minutes)+" min":"")+'</span><button type="button" class="ft-v2-complete" data-toggle-item="'+esc(x.id)+'" aria-pressed="'+complete+'" '+(lock&&!complete?"disabled":"")+'>'+(complete?"Completed ✓":lock?"Complete prerequisites first":pct(s)?pct(s)+"% in progress":"Mark complete")+"</button></div></article>";
}
function render(){
 if(loading){root.innerHTML='<div class="ft-v2-loading" role="status">Loading your learning journey…</div>';return}
 const ms=group().map(m=>({...m,lock:blocked(m),sections:m.sections.map(s=>({...s,lock:blocked(m)||(!s.legacy&&blocked(s)),topics:s.topics.filter(matches)})).filter(s=>activeFilter==="all"||s.topics.length)})).filter(m=>activeFilter==="all"||m.sections.length);
 if(!ms.length){root.innerHTML='<div class="ft-v2-empty">No topics in this view yet. Choose another section of your journey.</div>';return}
  const moduleHtml=ms.map((m,i)=>{
   const sectionHtml=m.sections.map((section,j)=>{
    const completeCount=section.topics.filter(topic=>progress.get(topic.id)?.status==="completed").length;
    const sectionTopics=section.topics.map(topic=>topicHtml(topic,section.lock||blocked(topic))).join("");
    const empty=sectionTopics?"":'<p class="ft-v2-empty">No topics in this section for the selected view.</p>';
    const open=collapsedSections.has(String(section.id))?"":"open";
    return `<details class="ft-v2-section" data-section-id="${esc(section.id)}" ${open}><summary><span class="ft-v2-section-kicker">SECTION ${String(j+1).padStart(2,"0")}</span><strong>${esc(section.title)}</strong>${section.description?`<span class="ft-v2-section-description">${esc(section.description)}</span>`:""}<small>${completeCount} / ${section.topics.length} topics complete</small></summary><div class="ft-v2-section-body">${sectionTopics}${empty}</div></details>`;
   }).join("");
   return `<section class="ft-v2-module"><header><span>MODULE ${String(i+1).padStart(2,"0")}</span><h3>${esc(m.title)}</h3><p>${esc(m.description||"")}</p></header>${sectionHtml}</section>`;
  }).join("");
  root.innerHTML=(syncMessage?`<p class="ft-v2-sync-note" role="status">${esc(syncMessage)}</p>`:"")+moduleHtml;
 root.querySelectorAll("details[data-section-id]").forEach(section=>section.addEventListener("toggle",()=>{const id=String(section.dataset.sectionId);if(section.open)collapsedSections.delete(id);else collapsedSections.add(id);}));
 root.querySelectorAll("[data-toggle-item]").forEach(b=>b.addEventListener("click",()=>void toggle(b.dataset.toggleItem,b)));
}
async function saveRemote(id,status,base){
 const {data:remote,error:readErr}=await client.from("track_item_progress").select("*").eq("user_id",activeUserId).eq("item_id",id).maybeSingle();if(readErr)throw readErr;
 const rev=Number(remote?.revision||0);if(remote&&rev>Number(base||0)&&remote.status!==status)throw new Error("Progress changed on another device. Your local change is kept here; review the latest state before retrying.");
 const now=new Date().toISOString(),payload={user_id:activeUserId,item_id:id,status,progress_percent:status==="completed"?100:0,started_at:remote?.started_at||now,completed_at:status==="completed"?(remote?.completed_at||now):null,revision:Math.max(rev,Number(base||0))+1,updated_at:now};
 const {data,error}=await client.from("track_item_progress").upsert(payload,{onConflict:"user_id,item_id"}).select().single();if(error)throw error;return data;
}
async function toggle(id,b){
 if(b.disabled)return;const old=progress.get(id)||{},status=old.status==="completed"?"not_started":"completed";b.disabled=true;b.textContent="Saving…";
 if(!navigator.onLine){const p={...old,user_id:activeUserId,item_id:id,status,progress_percent:status==="completed"?100:0,revision:Number(old.revision||0)+1,updated_at:new Date().toISOString()},q=queueRead();q.push({operationId:crypto.randomUUID?.()||Date.now()+"-"+id,itemId:id,status,baseRevision:Number(old.revision||0),progress:p});if(!queueWrite(q)){b.disabled=false;render();return}progress.set(id,p);syncMessage="Saved on this device · waiting for connection";render();return}
 try{const saved=await saveRemote(id,status,Number(old.revision||0));progress.set(id,saved);syncMessage="Progress saved";render();window.dispatchEvent(new CustomEvent("followtrack:v2-progress",{detail:{trackId:activeTrackId,itemId:id,status:saved.status}}))}
 catch(e){b.disabled=false;b.textContent="Retry save";const p=document.createElement("p");p.className="ft-v2-error";p.textContent=e.message||"Progress could not be saved. Try again.";b.closest(".ft-v2-item")?.append(p)}
}
async function flushQueue(){if(!activeTrackId||!activeUserId||!navigator.onLine)return;const q=queueRead();if(!q.length)return;const left=[];for(const op of q){try{progress.set(op.itemId,await saveRemote(op.itemId,op.status,op.baseRevision))}catch(e){left.push({...op,error:String(e.message||e)})}}queueWrite(left);syncMessage=left.length?left.length+" offline change(s) need review before syncing":"Offline changes synced";render()}
async function open(id){
 if(activeTrackId!==id)collapsedSections.clear();
 activeTrackId=id;loading=true;const home=document.getElementById("trackHomePage");if(home)home.hidden=true;document.querySelector(".shell")?.classList.remove("track-home-active");render();
 try{const [tr,ir,ur]=await Promise.all([client.from("learning_tracks").select("id,owner_id,name,subtitle,description,schema_version,curriculum_metadata,approval_status").eq("id",id).single(),client.from("track_items").select("*").eq("track_id",id).order("position"),client.auth.getUser()]);if(tr.error)throw tr.error;if(ir.error)throw ir.error;if(ur.error)throw ur.error;if(![2,3].includes(Number(tr.data.schema_version)))throw new Error("Unsupported AI curriculum version.");if(!ur.data?.user?.id)throw new Error("Sign in again to open this learning journey.");activeUserId=ur.data.user.id;items=ir.data||[];const ids=items.filter(isTopic).map(x=>x.id),pr=ids.length?await client.from("track_item_progress").select("*").in("item_id",ids):{data:[],error:null};if(pr.error)throw pr.error;progress=new Map((pr.data||[]).map(x=>[x.item_id,x]));for(const op of queueRead())progress.set(op.itemId,op.progress);setHeading(tr.data);window.dispatchEvent(new CustomEvent("followtrack:v3-open",{detail:{trackId:id,schemaVersion:Number(tr.data.schema_version),ownerId:tr.data.owner_id,approvalStatus:tr.data.approval_status}}));loading=false;render();const foot=document.querySelector(".footer");if(foot)foot.textContent="YOUR LEARNING JOURNEY · PROGRESS SAVES AUTOMATICALLY";if(navigator.onLine)void flushQueue();return true}
 catch(e){loading=false;root.innerHTML='<div class="ft-v2-error" role="alert">'+esc(e.message||"Could not open this learning journey.")+"</div>";return false}
}
document.addEventListener("click",e=>{const b=e.target.closest("[data-open-quest]");if(b&&b.dataset.ftV2Replay!=="1"){e.preventDefault();e.stopImmediatePropagation();const id=b.dataset.openQuest;void client.from("learning_tracks").select("schema_version").eq("id",id).maybeSingle().then(({data,error})=>{if(error)throw error;if([2,3].includes(Number(data?.schema_version)))return open(id);activeTrackId=null;items=[];progress=new Map();b.dataset.ftV2Replay="1";b.click();delete b.dataset.ftV2Replay}).catch(x=>console.error("Could not determine track format:",x));return}const v=e.target.closest("[data-view]");if(v&&activeTrackId&&["modules","topics","coding","machine","workspace","todo","completed","review"].includes(v.dataset.view)){e.preventDefault();e.stopImmediatePropagation();const x=v.dataset.view;activeFilter=x==="topics"?"topics":x==="coding"||x==="machine"?"practice":x==="workspace"?"challenges":x;document.querySelectorAll("[data-view]").forEach(y=>y.classList.toggle("active",y===v));render()}},true);
window.addEventListener("online",()=>{if(activeTrackId)void flushQueue()});window.addEventListener("offline",()=>{syncMessage="Offline · progress changes will be kept on this device";render()});
window.FollowTrackV2Runtime=Object.freeze({open,isOpen:()=>Boolean(activeTrackId),flushQueue});
})();