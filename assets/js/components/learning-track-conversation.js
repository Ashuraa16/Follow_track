(() => {
  "use strict";
  const $=id=>document.getElementById(id);
  const stage=$("voiceGuideStage"),canvas=$("voiceGuideCanvas"),avatar=$("voiceGuideAvatar");
  const start=$("learningGuideStart"),mute=$("voiceGuideMute"),finish=$("voiceGuideFinish");
  const status=$("voiceGuideStatus"),caption=$("voiceGuideCaption"),audioBox=$("voiceGuideAudio");
  const review=$("learningGuideReview"),fields=$("learningGuideReviewFields");
  if(!stage||!canvas||!start||!status||!caption||!fields)return;

  const profile={goal:"",goalCategory:"",currentLevel:"",desiredOutcome:"",timeline:"",availableTime:"",preferences:"",locale:"",context:""};
  const userAnswers=[],transcript=[];
  let socket=null,stream=null,context=null,processor=null,source=null,silent=null,outputGain=null,analyser=null;
  let audioReady=false,muted=false,finishing=false,closed=false,nextPlayAt=0,animation=null,three=null,scene=null,camera=null,renderer=null,head=null,ears=[],eyes=[],mouth=null,character=null,emotion="neutral",mouthOpen=0;
  const sources=new Set();

  const setState=(s,label)=>{avatar.dataset.state=s;status.lastElementChild.textContent=label;};
  const clean=s=>String(s||"").replace(/\\s+/g," ").trim().slice(0,1200);
  const classify=s=>{const x=s.toLowerCase();if(/python|program|coding|software|data|ai|sql|cloud|security/.test(x))return"technology";if(/career|job|role|interview|promotion/.test(x))return"career";if(/exam|certification|certificate|test/.test(x))return"exam";if(/language|spanish|french|english|japanese/.test(x))return"language";return"general";};

  async function mountAvatar(){
    if(renderer)return;
    try {
      three=await import("https://cdn.jsdelivr.net/npm/three@0.186.1/build/three.module.js");
      const T=three;
      scene=new T.Scene();
      camera=new T.PerspectiveCamera(34,1,.1,100);camera.position.set(0,2.25,7.8);camera.lookAt(0,1.92,0);
      renderer=new T.WebGLRenderer({canvas,alpha:true,antialias:true,powerPreference:"low-power"});
      renderer.setPixelRatio(Math.min(window.devicePixelRatio||1,1.6));
      renderer.setClearColor(0x000000,0);
      renderer.outputColorSpace=T.SRGBColorSpace;
      scene.add(new T.HemisphereLight(0xfff3fa,0xa49acb,2.1));
      const key=new T.DirectionalLight(0xfff8ed,3.2);key.position.set(-3,6,5);scene.add(key);
      const rim=new T.DirectionalLight(0xc5d5ff,1.8);rim.position.set(4,3,-3);scene.add(rim);
      const plush=new T.MeshStandardMaterial({color:0xfff5e9,roughness:.9});
      const cream=new T.MeshStandardMaterial({color:0xfffcf6,roughness:.8});
      const pink=new T.MeshStandardMaterial({color:0xffaabf,roughness:.8});
      const blush=new T.MeshStandardMaterial({color:0xf38eaa,roughness:.8,transparent:true,opacity:.45});
      const blue=new T.MeshStandardMaterial({color:0x51a3e8,roughness:.32});
      const dark=new T.MeshStandardMaterial({color:0x252138,roughness:.3});
      const shine=new T.MeshBasicMaterial({color:0xffffff});
      const green=new T.MeshStandardMaterial({color:0x7ac99a,roughness:.7});
      const sphere=new T.SphereGeometry(1,32,24);
      const part=(parent,material,pos,scale,geo=sphere)=>{const m=new T.Mesh(geo,material);m.position.set(...pos);m.scale.set(...scale);parent.add(m);return m;};
      character=new T.Group();scene.add(character);
      const body=new T.Group();character.add(body);
      part(body,plush,[0,1.06,0],[.76,.9,.6]);
      part(body,cream,[-.58,1.24,.12],[.25,.32,.25]);
      part(body,cream,[.58,1.24,.12],[.25,.32,.25]);
      part(body,plush,[-.42,.35,.05],[.38,.28,.45]);
      part(body,plush,[.42,.35,.05],[.38,.28,.45]);
      head=new T.Group();head.position.set(0,2.55,.05);character.add(head);
      part(head,plush,[0,0,0],[1.08,1.1,.88]);
      const earL=new T.Group();earL.position.set(-.64,.78,-.02);earL.rotation.z=.22;head.add(earL);ears.push(earL);
      part(earL,plush,[0,.67,0],[.35,.78,.25]);part(earL,pink,[0,.68,.222],[.19,.56,.055]);
      const earR=new T.Group();earR.position.set(.64,.78,-.02);earR.rotation.z=-.22;head.add(earR);ears.push(earR);
      part(earR,plush,[0,.67,0],[.35,.78,.25]);part(earR,pink,[0,.68,.222],[.19,.56,.055]);
      for(const x of [-.4,.4]){
        const eye=new T.Group();eye.position.set(x,.12,.745);head.add(eye);
        part(eye,cream,[0,0,0],[.235,.29,.1]);
        part(eye,blue,[0,-.015,.083],[.155,.19,.075]);
        part(eye,dark,[0,-.035,.14],[.083,.12,.045]);
        part(eye,shine,[-.045,.065,.18],[.047,.058,.025]);
        part(eye,shine,[.055,-.075,.177],[.019,.023,.012]);eyes.push(eye);
        part(head,blush,[x*1.55,-.28,.69],[.19,.095,.04]);
      }
      const nose=part(head,pink,[0,-.18,.84],[.105,.07,.052]);
      mouth=part(head,dark,[0,-.39,.835],[.14,.038,.035]);
      part(head,new T.MeshStandardMaterial({color:0xff829d,roughness:.5}),[0,-.43,.861],[.08,.035,.02]);
      // A tiny sprout keeps the silhouette playful without looking uncanny.
      const stem=new T.Mesh(new T.CylinderGeometry(.025,.035,.22,10),green);stem.position.set(0,1.12,0);head.add(stem);
      part(head,green,[-.1,1.26,0],[.11,.055,.045]);part(head,green,[.1,1.29,0],[.12,.055,.045]);
      const ground=new T.Mesh(new T.CircleGeometry(1.25,48),new T.MeshBasicMaterial({color:0xffffff,transparent:true,opacity:.22}));
      ground.rotation.x=-Math.PI/2;ground.position.y=.02;scene.add(ground);
      const resize=()=>{const r=canvas.getBoundingClientRect();if(!r.width||!r.height)return;renderer.setSize(r.width,r.height,false);camera.aspect=r.width/r.height;camera.updateProjectionMatrix();};
      new ResizeObserver(resize).observe(canvas);resize();
      let last=performance.now(),blink=0;
      const tick=now=>{
        animation=requestAnimationFrame(tick);
        const dt=Math.min(.05,(now-last)/1000);last=now;
        if(!renderer||!character)return;
        if(analyser){const bins=new Uint8Array(analyser.fftSize);analyser.getByteTimeDomainData(bins);let sum=0;for(const v of bins){const n=(v-128)/128;sum+=n*n;}mouthOpen=Math.min(1,Math.sqrt(sum/bins.length)*4.5);}
        const speaking=avatar.dataset.state==="speaking";
        const listening=avatar.dataset.state==="listening";
        const target=emotion==="surprised"?.9:emotion==="happy"?.45:emotion==="sad"?.15:speaking?Math.max(.08,mouthOpen):0;
        mouth.scale.y+=((.035+target*.24)-mouth.scale.y)*Math.min(1,dt*18);
        mouth.scale.x+=((.12+target*.11)-mouth.scale.x)*Math.min(1,dt*12);
        character.position.y=(speaking?Math.sin(now*.007)*.045:listening?Math.sin(now*.0015)*.025:0);
        head.rotation.z+=((emotion==="thinking"?.035:emotion==="confused"?.08:0)-head.rotation.z)*Math.min(1,dt*2);
        ears[0].rotation.z=.22+Math.sin(now*.0014)*.025+(speaking?Math.sin(now*.006)*.045:0);
        ears[1].rotation.z=-.22-Math.sin(now*.0014+1)*.025-(speaking?Math.sin(now*.006+1)*.045:0);
        blink-=dt;if(blink<=0){eyes.forEach(e=>e.scale.y=.08);setTimeout(()=>eyes.forEach(e=>e.scale.y=1),110);blink=2.8+Math.random()*3.4;}
        renderer.render(scene,camera);
      };
      tick(performance.now());
    } catch(_e){setState("idle","3D character could not load. Try refreshing this page.");}
  }

  const builderOverlay=document.getElementById("builderOverlay");
  if(builderOverlay){
    const observer=new MutationObserver(()=>{if(builderOverlay.classList.contains("open"))void mountAvatar();});
    observer.observe(builderOverlay,{attributes:true,attributeFilter:["class"]});
    if(builderOverlay.classList.contains("open"))void mountAvatar();
  }
  const resample16=input=>{
    const rate=context.sampleRate, length=Math.floor(input.length*16000/rate), out=new Int16Array(length);
    for(let i=0;i<length;i++){const at=i*rate/16000,lo=Math.floor(at),hi=Math.min(input.length-1,lo+1),mix=at-lo;const v=input[lo]*(1-mix)+input[hi]*mix;out[i]=Math.max(-1,Math.min(1,v))*32767;}
    return out.buffer;
  };
  function queueAudio(data){
    if(!context||!outputGain||data.byteLength<2)return;
    const pcm=new Int16Array(data,0,Math.floor(data.byteLength/2)),buffer=context.createBuffer(1,pcm.length,24000),channel=buffer.getChannelData(0);
    for(let i=0;i<pcm.length;i++)channel[i]=pcm[i]/32768;
    const node=context.createBufferSource();node.buffer=buffer;node.connect(outputGain);
    const startAt=Math.max(context.currentTime+.015,nextPlayAt);node.start(startAt);nextPlayAt=startAt+buffer.duration;sources.add(node);
    node.onended=()=>sources.delete(node);
  }
  function interruptAudio(){for(const s of sources){try{s.stop()}catch(_){}}sources.clear();nextPlayAt=context?.currentTime||0;}

  async function begin(){
    start.disabled=true;setState("thinking","Getting your 3D guide ready…");caption.textContent="One moment while I connect your voice guide.";
    await mountAvatar();if(!renderer){start.disabled=false;return;}
    try{
      context=new AudioContext({latencyHint:"interactive"});await context.resume();
      stream=await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:true,noiseSuppression:true,autoGainControl:true},video:false});
      const grant=await window.FollowTrackDashboard.createVoiceGuideSession();
      outputGain=context.createGain();analyser=context.createAnalyser();analyser.fftSize=256;outputGain.connect(analyser);analyser.connect(context.destination);
      source=context.createMediaStreamSource(stream);processor=context.createScriptProcessor(2048,1,1);silent=context.createGain();silent.gain.value=0;
      processor.onaudioprocess=e=>{if(socket?.readyState===WebSocket.OPEN&&audioReady&&!muted){const buf=resample16(e.inputBuffer.getChannelData(0));if(socket.bufferedAmount<65536)socket.send(buf);}};
      source.connect(processor);processor.connect(silent);silent.connect(context.destination);
      socket=new WebSocket(grant.websocketUrl);socket.binaryType="arraybuffer";
      socket.onopen=()=>socket.send(JSON.stringify({type:"session.start",token:grant.token}));
      socket.onmessage=event=>{
        if(event.data instanceof ArrayBuffer){queueAudio(event.data);return;}
        let e;try{e=JSON.parse(String(event.data))}catch(_){return;}
        if(e.type==="session.created"){
          socket.send(JSON.stringify({type:"input_audio.start"}));audioReady=true;setState("listening","I’m listening");
          socket.send(JSON.stringify({type:"input_text.create",text:"You are the warm, playful Follow Path learning guide. Greet me by asking what I want to learn. Ask one short, natural question at a time. Find my learning goal, current level, what I want to do with it, and any useful timeline or weekly time and learning preferences. Make it feel like a real friendly conversation, not a questionnaire. React to what I actually say without overpraising. Once you have the essentials, briefly recap and invite me to finish and review my learning brief."}));
        }else if(e.type==="transcript.delta"){caption.textContent=(caption.textContent==="I’m listening"?"":caption.textContent)+e.delta;}
        else if(e.type==="transcript.completed"){const value=clean(e.transcript);if(value){userAnswers.push(value);transcript.push({speaker:"You",text:value});caption.textContent=value;}setState("thinking","Thinking together");}
        else if(e.type==="response.text.delta"){caption.textContent=(caption.dataset.response||"")+e.delta;caption.dataset.response=caption.textContent;}
        else if(e.type==="response.emotion"){emotion=String(e.emotion||"neutral");avatar.dataset.emotion=emotion;}
        else if(e.type==="input_audio.speech_started"){interruptAudio();setState("hearing","I’m listening");}
        else if(e.type==="output_audio.started"){caption.dataset.response="";setState("speaking","Speaking");}
        else if(e.type==="output_audio.sentence_start"){caption.dataset.response="";caption.textContent=e.display_text||e.text||"";setState("speaking","Speaking");}
        else if(e.type==="output_audio.stopped"){if(finishing){showReview();}else{setState("listening","I’m listening");}}
        else if(e.type==="response.completed"){if(finishing)showReview();}
        else if(e.type==="error"){setState("idle",e.error?.code==="RATE_LIMITED"?"The free voice allowance is busy. Try again later.":"Voice connection problem. Please try again.");}
      };
      socket.onerror=()=>{setState("idle","Voice connection problem. Please try again.");};
      socket.onclose=()=>{if(!closed&&!finishing)setState("idle","Voice session ended. You can try again.");};
    }catch(error){
      endSession();start.disabled=false;
      const msg=error?.name==="NotAllowedError"?"Allow microphone access to talk with your guide.":(error?.message||"Could not start the voice guide.");
      setState("idle",msg);caption.textContent=msg;
    }
  }
  function endSession(){
    closed=true;audioReady=false;
    try{if(socket?.readyState===WebSocket.OPEN){socket.send(JSON.stringify({type:"input_audio.stop"}));socket.close(1000,"guide_finished");}}catch(_){}
    try{processor?.disconnect();source?.disconnect();silent?.disconnect();}catch(_){}
    stream?.getTracks().forEach(t=>t.stop());processor=null;source=null;silent=null;stream=null;
    if(context){context.close().catch(()=>{});context=null;}
    audioBox?.pause();mute.hidden=true;finish.hidden=true;
  }
  function showReview(){
    if(stage.hidden||!review.hidden)return;
    endSession();stage.hidden=true;review.hidden=false;
    profile.goal=userAnswers[0]||"";profile.goalCategory=classify(profile.goal);
    profile.currentLevel=userAnswers[1]||"";
    profile.desiredOutcome=userAnswers[2]||"";
    profile.timeline=userAnswers.find(x=>/\b(by|before|in \d+|month|date|deadline|summer|winter|year)\b/i.test(x))||"";
    profile.availableTime=userAnswers.find(x=>/\b(week|weekly|hours?|minutes?|days per)\b/i.test(x))||"";
    profile.preferences=userAnswers.slice(3).find(x=>x!==profile.timeline&&x!==profile.availableTime)||"";
    fields.replaceChildren();
    const labels={goal:"What you want to learn",currentLevel:"Where you’re starting",desiredOutcome:"What success looks like",timeline:"Target timeframe",availableTime:"Time each week",preferences:"Learning preferences",locale:"Language or region",context:"Helpful context"};
    Object.entries(labels).forEach(([key,label])=>{const wrap=document.createElement("label");wrap.className="learning-guide-review-field";const name=document.createElement("span");name.textContent=label;const input=document.createElement(key==="desiredOutcome"||key==="context"?"textarea":"input");input.value=profile[key]||"";input.dataset.key=key;input.maxLength=1200;if(key==="goal")input.required=true;input.addEventListener("input",()=>profile[key]=input.value);wrap.append(name,input);fields.append(wrap);});
    const transcriptBox=$("voiceGuideTranscript");if(transcriptBox)transcriptBox.textContent=transcript.map(x=>x.speaker+": "+x.text).join("\n\n");
    window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
    $("learningGuidePreparePrompt")?.addEventListener("click",()=>document.dispatchEvent(new CustomEvent("learning-guide-ready")),{once:true});
  }
  start.addEventListener("click",begin);
  mute.addEventListener("click",()=>{muted=!muted;stream?.getAudioTracks().forEach(t=>t.enabled=!muted);mute.setAttribute("aria-pressed",String(muted));mute.textContent=muted?"Unmute microphone":"Mute microphone";});
  finish.addEventListener("click",()=>{finishing=true;setState("thinking","Wrapping up your brief…");if(userAnswers.length)showReview();else{setState("idle","Tell me your learning goal first.");finishing=false;}});
  $("learningGuideRestart")?.addEventListener("click",()=>{location.reload();});
  window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
})();