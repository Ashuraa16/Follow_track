(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const start = $("learningGuideStart"), mute = $("voiceGuideMute"), finish = $("voiceGuideFinish");
  const avatar = $("voiceGuideAvatar"), caption = $("voiceGuideCaption"), status = $("voiceGuideStatus");
  const audio = $("voiceGuideAudio"), review = $("learningGuideReview"), fields = $("learningGuideReviewFields");
  if (!start || !avatar || !caption || !status || !audio || !fields) return;
  const profile = {goal:"",goalCategory:"",currentLevel:"",desiredOutcome:"",timeline:"",availableTime:"",preferences:"",locale:"",context:""};
  const transcript = [];
  let pc = null, stream = null, channel = null, authToken = "", interactionId = "", muted = false, finished = false, pendingBrief = null;\n  const liveTranscripts = new Map();
  const setState = (s, text) => { avatar.dataset.state=s; status.lastElementChild.textContent=text; };
  const setCaption = (s, speaker) => { caption.textContent=s; if(s) transcript.push({speaker,text:s}); };
  const clean = v => String(v || "").replace(/\s+/g," ").trim().slice(0,1200);
  function send(event){ if(channel?.readyState==="open") channel.send(JSON.stringify(event)); }
  function showReview(data) {
    if(finished) return;
    Object.assign(profile, data || {});
    profile.goal=clean(profile.goal); profile.goalCategory=clean(profile.goalCategory)||"general";
    if(!profile.goal) { setState("listening","Tell me what you’d like to learn first."); return; }
    finished=true; pendingBrief=null; teardown(false); $("voiceGuideStage").hidden=true; review.hidden=false;
    const labels={goal:"What you want to learn",currentLevel:"Where you’re starting",desiredOutcome:"What success looks like",timeline:"Target timeframe",availableTime:"Time each week",preferences:"Learning preferences",locale:"Language or region",context:"Helpful context"};
    fields.replaceChildren();
    Object.keys(labels).forEach(key=>{
      const wrap=document.createElement("label"); wrap.className="learning-guide-review-field";
      const name=document.createElement("span"); name.textContent=labels[key];
      const input=document.createElement(key==="context"||key==="desiredOutcome"?"textarea":"input");
      input.value=profile[key]||""; input.dataset.key=key; input.maxLength=1200;
      if(key==="goal") input.required=true;
      input.addEventListener("input",()=>profile[key]=input.value);
      wrap.append(name,input); fields.appendChild(wrap);
    });
    const transcriptBox=$("voiceGuideTranscript"); if(transcriptBox) transcriptBox.textContent=transcript.map(t=>(t.speaker==="user"?"You: ":"Guide: ")+t.text).join("\n\n");
    window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
    $("learningGuidePreparePrompt")?.addEventListener("click",()=>document.dispatchEvent(new CustomEvent("learning-guide-ready")),{once:true});
    $("learningGuideRestart")?.addEventListener("click",()=>location.reload(),{once:true});
  }
  function teardown(update=true){
    try{channel?.close();pc?.close();stream?.getTracks().forEach(t=>t.stop());}catch(_){}
    channel=null;pc=null;stream=null; audio.srcObject=null; mute.hidden=true; finish.hidden=true;
    if(update&&!finished) setState("idle","Voice session ended");
  }
  function handleMessage(raw) {
    let e; try{e=JSON.parse(raw)}catch(_){return}
    const type=e.event_type || e.type || "";
    if(type==="output.transcript.start"){
      liveTranscripts.set(e.transcript_id,{speaker:e.source==="user"?"user":"model",text:""});
      return;
    }
    if(type==="output.transcript.delta"){
      const item=liveTranscripts.get(e.transcript_id);
      if(item && e.transcription_type!=="interim" && e.text){
        item.text+=e.text; caption.textContent=item.text;
        setState(item.speaker==="user"?"thinking":"speaking",item.speaker==="user"?"Listening":"Speaking");
      }
      return;
    }
    if(type==="output.transcript.stop"){
      const item=liveTranscripts.get(e.transcript_id);
      if(item){transcript.push(item);liveTranscripts.delete(e.transcript_id);}
      return;
    }
    if(type==="function_call" || e.function_call){
      const call=e.function_call || e;
      if(call.name==="complete_learning_brief"){
        const args=call.arguments || {};
        Object.assign(profile,args); pendingBrief={...profile};
        send({event_type:"function_result",call_id:call.call_id||call.id,name:call.name,is_error:false,result:{ok:true}});
        setState("thinking","Finishing your learning brief…");
        setTimeout(()=>{if(pendingBrief&&!finished)showReview(pendingBrief);},7000);
      }
      return;
    }
    if(type==="output.audio.stop" || (type==="interaction.status_update" && e.status==="idle")){
      if(pendingBrief) showReview(pendingBrief);
      else setState("listening","I’m listening");
      return;
    }
    if(type==="output.interrupted"){setState("listening","I’m listening");return;}
    if(type==="error"){caption.textContent="The voice connection had a problem. Please try again.";setState("idle","Connection problem");return;}
  }
  async function begin(){
    start.disabled=true; setState("thinking","Connecting your voice guide…");
    try {
      const auth=await window.FollowTrackDashboard.createVoiceGuideSession();
      interactionId=auth.interactionId; authToken=auth.authToken;
      stream=await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:true,noiseSuppression:true},video:false});
      pc=new RTCPeerConnection(); pc.addTrack(stream.getAudioTracks()[0],stream);
      pc.ontrack=e=>{audio.srcObject=e.streams[0];audio.play().catch(()=>{});};
      pc.onconnectionstatechange=()=>{if(pc?.connectionState==="connected"){setState("listening","I’m listening");mute.hidden=false;finish.hidden=false;}};
      channel=pc.createDataChannel("events"); channel.onmessage=e=>handleMessage(e.data);
      channel.onopen=()=>{
        setState("speaking","Your guide is greeting you");
        send({event_type:"input",content:[{type:"text",text:"Start warmly and naturally. Ask one short question at a time. Learn: the user's learning goal, current level, concrete desired outcome, timeframe or weekly availability, and learning preferences or useful context. Keep it concise and friendly. Never claim facts about trends unless relevant and reliable. When there is enough information, summarize briefly and ask for confirmation, then call complete_learning_brief with the known fields. Do not ask for fields already answered. If an answer includes several details, capture them all."}]});
      };
      const offer=await pc.createOffer(); await pc.setLocalDescription(offer);
      await new Promise(resolve=>{if(pc.iceGatheringState==="complete")resolve();else{const fn=()=>{if(pc.iceGatheringState==="complete"){pc.removeEventListener("icegatheringstatechange",fn);resolve();}};pc.addEventListener("icegatheringstatechange",fn);setTimeout(resolve,5000);}});
      const response=await fetch("https://generativelanguage.googleapis.com/v1beta/interactions/"+encodeURIComponent(interactionId)+":webrtc?auth_token="+encodeURIComponent(authToken),{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({offer_sdp:pc.localDescription.sdp})});
      if(!response.ok) throw new Error("Google voice connection failed. The free voice quota may be unavailable right now.");
      const answer=await response.json(); await pc.setRemoteDescription({type:"answer",sdp:answer.answer_sdp});
    } catch(error) {
      teardown(false); start.disabled=false;
      const msg=error?.name==="NotAllowedError"?"Microphone access is needed to talk with your guide.":(error?.message||"Could not start the voice guide.");
      setState("idle",msg); caption.textContent=msg;
    }
  }
  start.addEventListener("click",begin);
  mute.addEventListener("click",()=>{muted=!muted;stream?.getAudioTracks().forEach(t=>t.enabled=!muted);mute.setAttribute("aria-pressed",String(muted));mute.textContent=muted?"Unmute microphone":"Mute microphone";});
  finish.addEventListener("click",()=>{send({event_type:"input",content:[{type:"text",text:"Please make a concise summary of what I told you, then call complete_learning_brief with the fields you know."}]});setState("thinking","Putting your learning brief together…");setTimeout(()=>{if(!finished){caption.textContent="I couldn’t finish the voice summary. Try once more, or close and restart.";setState("idle","Ready to try again");}},8000);});
  window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
})();