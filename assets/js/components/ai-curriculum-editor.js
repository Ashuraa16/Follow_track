(() => {
  "use strict";
  const client = window.FollowTrackSupabase?.client;
  if (!client) return;
  let activeTrackId = null, activeApprovalStatus = null, isOwner = false, dialog, editor, status, saveButton, openButton;
  const allowedTypes = new Set(["lesson","concept","reading","video","exercise","drill","coding_task","research_task","project","quiz","reflection","simulation","field_practice","review","checkpoint","other"]);
  const fail = message => { throw new Error(message); };

  function ensureButton() {
    if (openButton?.isConnected) return;
    const top = document.querySelector(".top-right");
    if (!top) return;
    openButton = document.createElement("button");
    openButton.type = "button"; openButton.id = "editAiCurriculum";
    openButton.className = "btn subtle"; openButton.textContent = "Edit AI curriculum";
    openButton.hidden = true;
    openButton.addEventListener("click", () => void openEditor());
    top.insertBefore(openButton, top.firstChild);
  }

  function ensureDialog() {
    if (dialog?.isConnected) return;
    dialog = document.createElement("dialog");
    dialog.className = "ft-curriculum-editor";
    dialog.setAttribute("aria-labelledby","ftCurriculumEditorTitle");
    const shell=document.createElement("div");shell.className="ft-curriculum-editor-shell";
    const header=document.createElement("header"),heading=document.createElement("div");
    const title=document.createElement("h2");title.id="ftCurriculumEditorTitle";title.textContent="Edit AI curriculum";
    const subtitle=document.createElement("p");subtitle.textContent="Edit the complete Track → Modules → Sections → Topics structure. Keep IDs and semantic keys unchanged when editing existing topics so their progress stays attached.";
    heading.append(title,subtitle);
    const close=document.createElement("button");close.type="button";close.className="ft-curriculum-editor-close";close.textContent="×";close.setAttribute("aria-label","Close curriculum editor");close.addEventListener("click",()=>dialog.close());
    header.append(heading,close);
    editor=document.createElement("textarea");editor.className="ft-curriculum-editor-json";editor.spellcheck=false;editor.setAttribute("aria-label","AI curriculum JSON");
    status=document.createElement("p");status.className="ft-curriculum-editor-status";status.setAttribute("role","status");
    const footer=document.createElement("footer"),cancel=document.createElement("button");cancel.type="button";cancel.className="btn subtle";cancel.textContent="Cancel";cancel.addEventListener("click",()=>dialog.close());
    saveButton=document.createElement("button");saveButton.type="button";saveButton.className="btn primary";saveButton.textContent="Save curriculum";saveButton.addEventListener("click",()=>void saveCurriculum());
    footer.append(cancel,saveButton);shell.append(header,editor,status,footer);dialog.append(shell);
    dialog.addEventListener("click",event=>{if(event.target===dialog)dialog.close()});document.body.append(dialog);
  }

  function validate(pack) {
    if(!pack||pack.format!=="follow-track-curriculum"||Number(pack.schemaVersion)!==3)fail("This must be a Follow Track curriculum with schemaVersion 3.");
    if(!pack.track||!String(pack.track.name||"").trim()||!String(pack.track.goal||"").trim()||!String(pack.track.desiredOutcome||"").trim())fail("Track name, goal and desired outcome are required.");
    if(!Array.isArray(pack.modules)||!pack.modules.length)fail("Add at least one module.");
    const ids=new Set(),keys=new Set();
    const add=(node,label)=>{if(!node||typeof node!=="object")fail(label+" must be an object.");if(typeof node.id!=="string"||! /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(node.id))fail(label+" needs a valid UUID.");if(typeof node.key!=="string"||! /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(node.key))fail(label+" needs a lowercase kebab-case semantic key.");if(ids.has(node.id)||keys.has(node.key))fail("IDs and semantic keys must be unique. Duplicate: "+node.key);ids.add(node.id);keys.add(node.key);};
    pack.modules.forEach((m,mi)=>{add(m,"Module "+(mi+1));if(m.position!==mi)fail("Module positions must be contiguous and start at zero.");if(!Array.isArray(m.sections)||!m.sections.length)fail("Every module must contain at least one section.");
      m.sections.forEach((s,si)=>{add(s,"Section "+(mi+1)+"."+(si+1));if(s.position!==si)fail("Section positions must be contiguous and start at zero.");if(!Array.isArray(s.topics)||!s.topics.length)fail("Every section must contain at least one topic.");
        s.topics.forEach((t,ti)=>{add(t,"Topic "+(mi+1)+"."+(si+1)+"."+(ti+1));if(t.position!==ti)fail("Topic positions must be contiguous and start at zero.");if(!allowedTypes.has(t.type))fail("Unsupported topic type: "+t.type);if(t.required!==false&&(!Array.isArray(t.completionCriteria)||!t.completionCriteria.length))fail("Every required topic needs completion criteria.");if(!t.content||typeof t.content!=="object"||Array.isArray(t.content))fail("Topic content must be a JSON object.");if(!Array.isArray(t.resources))fail("Topic resources must be an array.");for(const r of t.resources)if(!r||typeof r.url!=="string"||!/^https:\/\//i.test(r.url))fail("Every resource link must use HTTPS.");});
      });
    });
    if(!Array.isArray(pack.globalResources))fail("Global resources must be an array.");
    for(const resource of pack.globalResources)if(!resource||typeof resource.url!=="string"||!/^https:\/\//i.test(resource.url))fail("Every global resource link must use HTTPS.");
    return pack;
  }

  async function buildCurriculum() {
    if(activeApprovalStatus==="pending"||activeApprovalStatus==="rejected"){
      const {data,error}=await client.rpc("get_my_ai_submission_v3",{p_track_id:activeTrackId});
      if(error)throw error;
      if(!data?.curriculum)fail("Your submission could not be loaded.");
      activeApprovalStatus=data.approvalStatus||activeApprovalStatus;
      return data.curriculum;
    }
    const [tr,ir,ur]=await Promise.all([
      client.from("learning_tracks").select("id,owner_id,name,schema_version,curriculum_metadata,approval_status").eq("id",activeTrackId).single(),
      client.from("track_items").select("*").eq("track_id",activeTrackId).order("position"),
      client.auth.getUser()
    ]);
    if(tr.error)throw tr.error;if(ir.error)throw ir.error;if(ur.error)throw ur.error;
    if(Number(tr.data.schema_version)!==3)fail("This editor only supports AI curriculum v3.");
    activeApprovalStatus=tr.data.approval_status||activeApprovalStatus;
    if(!ur.data?.user?.id||tr.data.owner_id!==ur.data.user.id)fail("Only the track owner can edit this curriculum.");
    const rows=ir.data||[];
    const topic=x=>({id:x.id,key:x.item_key,type:x.item_type,title:x.title,description:x.description,position:x.position,estimatedMinutes:x.estimated_minutes,required:x.is_required,completionCriteria:x.completion_criteria||[],content:x.content||{},resources:x.resources||[],dependsOnKeys:x.dependencies||[]});
    const modules=rows.filter(x=>x.item_type==="module"&&!x.parent_item_id).map(m=>({
      id:m.id,key:m.item_key,title:m.title,summary:m.description,position:m.position,estimatedMinutes:m.estimated_minutes,prerequisiteModuleKeys:m.dependencies||[],
      sections:rows.filter(x=>x.parent_item_id===m.id&&x.item_type==="section").map(s=>({
        id:s.id,key:s.item_key,title:s.title,summary:s.description,position:s.position,estimatedMinutes:s.estimated_minutes,prerequisiteSectionKeys:s.dependencies||[],
        topics:rows.filter(x=>x.parent_item_id===s.id&&!["module","section"].includes(x.item_type)).map(topic)
      }))
    }));
    const metadata=tr.data.curriculum_metadata||{};return {...metadata,track:{...(metadata.track||{}),name:tr.data.name,subtitle:tr.data.subtitle,description:tr.data.description},format:"follow-track-curriculum",schemaVersion:3,promptVersion:metadata.promptVersion||"3.0.0",modules};
  }

  async function openEditor(preloadedPack = null) {
    if(!activeTrackId||!isOwner)return;
    ensureDialog();status.textContent="Loading the latest saved curriculum…";editor.value="";saveButton.disabled=true;dialog.showModal();
    try{const pack=preloadedPack||await buildCurriculum();editor.value=JSON.stringify(pack,null,2);status.textContent=activeApprovalStatus==="rejected"?"This submission was rejected. Save to send the revised curriculum back for approval.":"Loaded. Changes are not saved until you select Save curriculum.";saveButton.textContent=activeApprovalStatus==="rejected"?"Save and resubmit":"Save curriculum";saveButton.disabled=false;}
    catch(error){status.textContent=error.message||"Could not load this curriculum.";}
  }

  async function saveCurriculum() {
    if(!activeTrackId||!isOwner||saveButton.disabled)return;
    let pack;try{pack=validate(JSON.parse(editor.value));}catch(error){status.textContent=error.message||"The curriculum JSON is invalid.";return;}
    const resubmitting=activeApprovalStatus==="rejected";
    if(!window.confirm((resubmitting?"Resubmit this revised curriculum for Super Admin approval? ":"Save these curriculum changes? ")+"Progress for topics you remove will also be removed. Existing topic progress is preserved when its semantic key remains unchanged."))return;
    saveButton.disabled=true;saveButton.textContent=resubmitting?"Resubmitting…":"Saving…";status.textContent=resubmitting?"Sending the revised track for approval…":"Validating and saving your curriculum…";
    try{const wasSubmission=activeApprovalStatus==="pending"||activeApprovalStatus==="rejected";const rpcName=resubmitting?"resubmit_ai_track_v3":"save_ai_track_v3";const {error}=await client.rpc(rpcName,{p_track_id:activeTrackId,p_curriculum:pack});if(error)throw error;if(resubmitting)activeApprovalStatus="pending";dialog.close();if(wasSubmission){window.dispatchEvent(new CustomEvent("followtrack:submission-updated"));}else{await window.FollowTrackV2Runtime?.open?.(activeTrackId);window.dispatchEvent(new CustomEvent("followtrack:submission-updated"));}}
    catch(error){status.textContent=error.message||"Could not save the curriculum.";}
    finally{saveButton.disabled=false;saveButton.textContent=activeApprovalStatus==="rejected"?"Save and resubmit":"Save curriculum";}
  }

  window.addEventListener("followtrack:v3-open",event=>{
    ensureButton();const d=event.detail||{};activeTrackId=d.trackId||null;activeApprovalStatus=d.approvalStatus||null;
    void client.auth.getUser().then(({data,error})=>{if(error)throw error;isOwner=Boolean(d.schemaVersion===3&&data?.user?.id&&d.ownerId===data.user.id);if(openButton)openButton.hidden=!isOwner;}).catch(()=>{isOwner=false;if(openButton)openButton.hidden=true;});
  });
  async function openForTrack(trackId){
    ensureButton();
    const {data,error}=await client.rpc("get_my_ai_submission_v3",{p_track_id:trackId});
    if(error)throw error;
    if(!data?.curriculum)fail("Your pending/rejected submission could not be loaded.");
    activeTrackId=trackId;activeApprovalStatus=data.approvalStatus||null;isOwner=true;
    if(openButton)openButton.hidden=false;
    await openEditor(data.curriculum);
  }
  window.FollowTrackCurriculumEditor=Object.freeze({openForTrack});
  window.addEventListener("followtrack:auth",event=>{if(event.detail?.event==="SIGNED_OUT"){isOwner=false;if(openButton)openButton.hidden=true;}});
  ensureButton();
})();
