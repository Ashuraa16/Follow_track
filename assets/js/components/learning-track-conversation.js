(() => {
  "use strict";
  const $=id=>document.getElementById(id);
  const stage=$("voiceGuideStage"),canvas=$("voiceGuideCanvas"),avatar=$("voiceGuideAvatar");
  const start=$("learningGuideStart"),pause=$("voiceGuideMute"),finish=$("voiceGuideFinish");
  const status=$("voiceGuideStatus"),caption=$("voiceGuideCaption");
  const review=$("learningGuideReview"),fields=$("learningGuideReviewFields");
  if(!stage||!canvas||!avatar||!start||!status||!caption||!fields)return;

  const MODEL="SmolLM2-135M-Instruct-q0f16-MLC";
  const profile={goal:"",goalCategory:"general",currentLevel:"",desiredOutcome:"",timeline:"",availableTime:"",preferences:"",locale:"",context:""};
  const answers=[],history=[];
  let engine=null,enginePromise=null,recognition=null,active=false,paused=false,waitingForSpeech=false,finishAfterSpeech=false;
  let T=null,scene=null,camera=null,renderer=null,root=null,head=null,ears=[],eyes=[],lids=[],brows=[],arms=[],mouth=null,smile=null,tongue=null;
  let raf=0,observer=null,blinkAt=0,blinkStart=-1,gazeX=0,gazeY=0,gazeChange=0,waveUntil=0,emotion="curious";
  const reduceMotion=window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const systemPrompt="You are a kind, playful learning companion in Follow Path. Sound natural, concise, warm, and curious, like a friendly animated bunny. Ask one simple question at a time, never sound like a form or checklist, and do not overpraise. You need to learn six things in order: what the learner wants to learn; their current level; what they want to do with it; their target timeframe; how much time they can spend each week; and preferred learning style or constraints. On the first turn, greet briefly and ask what they want to learn. After each answer, acknowledge one detail naturally and ask only for the next missing item. Never ask multiple questions at once. Keep each spoken response under 24 words. Do not mention software, model downloads, providers, privacy policy, or setup.";
  const setState=(state,label)=>{avatar.dataset.state=state;const node=status.lastElementChild;if(node)node.textContent=label;};
  const clean=value=>String(value||"").replace(/\s+/g," ").trim().slice(0,1200);
  const classify=value=>{const x=value.toLowerCase();if(/python|program|coding|software|data|ai|sql|cloud|security/.test(x))return"technology";if(/career|job|role|interview|promotion/.test(x))return"career";if(/exam|certification|certificate|test/.test(x))return"exam";if(/language|spanish|french|english|japanese/.test(x))return"language";return"general";};
  function material(color,roughness=.72,metalness=0){return new T.MeshStandardMaterial({color,roughness,metalness});}
  function sphere(parent,mat,pos,scale){const m=new T.Mesh(new T.SphereGeometry(1,40,28),mat);m.position.set(pos[0],pos[1],pos[2]);m.scale.set(scale[0],scale[1],scale[2]);parent.add(m);return m;}
  function curve(parent,points,radius,mat){const path=new T.CatmullRomCurve3(points.map(p=>new T.Vector3(p[0],p[1],p[2])));const mesh=new T.Mesh(new T.TubeGeometry(path,24,radius,8,false),mat);parent.add(mesh);return mesh;}
  async function mountAvatar(){
    if(renderer||!canvas.isConnected)return;
    try{
      T=await import("https://cdn.jsdelivr.net/npm/three@0.186.1/build/three.module.js");
      scene=new T.Scene();
      camera=new T.PerspectiveCamera(32,1,.1,40);camera.position.set(0,2.25,7.7);camera.lookAt(0,2.05,0);
      renderer=new T.WebGLRenderer({canvas,alpha:true,antialias:true,powerPreference:"low-power"});
      renderer.setPixelRatio(Math.min(window.devicePixelRatio||1,1.5));renderer.setClearColor(0x000000,0);renderer.outputColorSpace=T.SRGBColorSpace;
      scene.add(new T.HemisphereLight(0xfff4f6,0x9a83aa,2.3));
      const key=new T.DirectionalLight(0xfff4e8,3.1);key.position.set(-3,6,6);scene.add(key);
      const rim=new T.DirectionalLight(0xbcc9ff,1.6);rim.position.set(4,3,-4);scene.add(rim);
      const fur=material(0xfff2e4,.83),cream=material(0xfffbf6,.8),inner=material(0xf79caa,.75),pink=material(0xe9829c,.55),eyeWhite=material(0xffffff,.25),iris=material(0x65aee8,.28),pupil=material(0x28304a,.2),shine=new T.MeshBasicMaterial({color:0xffffff}),brow=material(0x77515a,.75),mint=material(0x8acfb2,.65),shadow=new T.MeshBasicMaterial({color:0xd9c7e8,transparent:true,opacity:.3});
      root=new T.Group();scene.add(root);
      const body=new T.Group();root.add(body);
      sphere(body,fur,[0,1.05,0],[.57,.75,.43]);
      sphere(body,cream,[0,1.08,.34],[.36,.48,.13]);
      sphere(body,fur,[-.35,.42,.08],[.31,.27,.37]);sphere(body,fur,[.35,.42,.08],[.31,.27,.37]);
      sphere(body,cream,[-.38,.3,.2],[.32,.16,.33]);sphere(body,cream,[.38,.3,.2],[.32,.16,.33]);
      const tail=sphere(body,cream,[0,.65,-.42],[.23,.23,.23]);
      const scarf=new T.Mesh(new T.TorusGeometry(.4,.09,12,32),mint);scarf.rotation.x=Math.PI/2;scarf.position.set(0,1.68,.02);body.add(scarf);
      const scarfEnd=sphere(body,mint,[.24,1.45,.25],[.11,.27,.09]);scarfEnd.rotation.z=-.35;
      head=new T.Group();head.position.set(0,2.12,.02);root.add(head);
      sphere(head,fur,[0,0,0],[.82,.84,.7]);
      sphere(head,cream,[0,-.23,.51],[.38,.27,.2]);
      sphere(head,cream,[-.15,-.34,.6],[.19,.14,.1]);sphere(head,cream,[.15,-.34,.6],[.19,.14,.1]);
      const nose=sphere(head,pink,[0,-.22,.705],[.085,.06,.045]);
      curve(head,[[-.01,-.27,.704],[0,-.32,.711],[.01,-.27,.704]],.012,brow);
      smile=curve(head,[[-.18,-.43,.64],[-.1,-.5,.69],[0,-.51,.7],[.1,-.5,.69],[.18,-.43,.64]],.018,brow);
      mouth=sphere(head,pupil,[0,-.47,.68],[.12,.018,.025]);mouth.visible=false;
      tongue=sphere(head,inner,[0,-.51,.704],[.065,.01,.012]);tongue.visible=false;
      for(const x of [-.42,.42])sphere(head,material(0xf0a0ad,.8),[x,-.28,.57],[.13,.07,.025]);
      for(const x of [-.3,.3]){
        const e=new T.Group();e.position.set(x,.07,.59);head.add(e);eyes.push(e);
        sphere(e,eyeWhite,[0,0,0],[.145,.18,.092]);
        sphere(e,iris,[0,-.012,.078],[.094,.119,.05]);
        sphere(e,pupil,[0,-.026,.119],[.051,.076,.028]);
        sphere(e,shine,[-.032,.034,.145],[.028,.032,.012]);
        sphere(e,shine,[.036,-.062,.143],[.012,.016,.008]);
        const lid=sphere(e,fur,[0,.16,.092],[.15,.012,.095]);lids.push(lid);
        const browCurve=curve(head,[[x-.13,.31,.58],[x,.36,.63],[x+.13,.31,.58]],.024,brow);brows.push(browCurve);
      }
      const earSets=[];
      for(const x of [-.47,.47]){
        const ear=new T.Group();ear.position.set(x,.59,-.02);ear.rotation.z=x<0?.18:-.18;head.add(ear);ears.push(ear);earSets.push(ear);
        sphere(ear,fur,[0,.55,0],[.25,.64,.17]);
        sphere(ear,inner,[0,.56,.139],[.155,.48,.045]);
        sphere(ear,cream,[0,.17,.14],[.13,.19,.04]);
      }
      for(const x of [-.54,.54]){
        const arm=new T.Group();arm.position.set(x,1.42,.02);root.add(arm);arms.push(arm);
        sphere(arm,fur,[0,-.24,.06],[.19,.34,.2]);
        sphere(arm,cream,[0,-.47,.13],[.16,.14,.15]);
        for(let i=0;i<3;i++)sphere(arm,cream,[(i-1)*.07,-.52,.24],[.025,.05,.025]);
      }
      const floor=new T.Mesh(new T.CircleGeometry(1.15,48),shadow);floor.rotation.x=-Math.PI/2;floor.position.y=.04;scene.add(floor);
      const resize=()=>{if(!renderer)return;const r=canvas.getBoundingClientRect();if(!r.width||!r.height)return;renderer.setSize(r.width,r.height,false);camera.aspect=r.width/r.height;camera.updateProjectionMatrix();};
      new ResizeObserver(resize).observe(canvas);resize();
      let last=performance.now();blinkAt=last+800;gazeChange=last+1300;
      function tick(now){
        raf=requestAnimationFrame(tick);const dt=Math.min(.05,(now-last)/1000);last=now;
        if(!renderer||!root)return;
        if(now>gazeChange){gazeX=(Math.random()-.5)*.18;gazeY=(Math.random()-.5)*.1;gazeChange=now+1200+Math.random()*2100;}
        if(now>=blinkAt&&blinkStart<0){blinkStart=now;blinkAt=now+2400+Math.random()*2700;}
        const blink=blinkStart>=0?Math.max(0,1-(now-blinkStart)/150):0;
        if(blinkStart>=0&&now-blinkStart>150)blinkStart=-1;
        lids.forEach(l=>{l.scale.y=.012+blink*.185;l.position.y=.16-blink*.015;});
        eyes.forEach(e=>{e.rotation.y+=((gazeX-e.rotation.y)*Math.min(1,dt*6));e.rotation.x+=((gazeY-e.rotation.x)*Math.min(1,dt*6));});
        const listening=avatar.dataset.state==="listening",speaking=avatar.dataset.state==="speaking",thinking=avatar.dataset.state==="thinking";
        const waving=now<waveUntil;
        root.position.y=reduceMotion?0:Math.sin(now*.0017)*(speaking?.035:.018);
        root.rotation.y+=((gazeX*.35-root.rotation.y)*Math.min(1,dt*2));
        head.rotation.x+=(((listening?-.035:thinking?.04:0)-head.rotation.x)*Math.min(1,dt*3));
        head.rotation.z+=(((listening?.07:emotion==="happy"?-.025:0)-head.rotation.z)*Math.min(1,dt*3));
        ears[0].rotation.z=.18+Math.sin(now*.0015)*.04+(speaking?Math.sin(now*.005)*.09:0);
        ears[1].rotation.z=-.18-Math.sin(now*.0015+1)*.04-(speaking?Math.sin(now*.005+1)*.09:0);
        arms[0].rotation.z=-.15+Math.sin(now*.002)*.04;
        arms[1].rotation.z=waving?1.15+Math.sin(now*.012)*.25:.15+Math.sin(now*.0018)*.035;
        mouth.visible=speaking;smile.visible=!speaking;tongue.visible=speaking;
        if(speaking){mouth.scale.y=.045+Math.abs(Math.sin(now*.018))*.1;tongue.scale.y=.01+mouth.scale.y*.25;}
        else{mouth.scale.y=.018;tongue.scale.y=.01;}
        renderer.render(scene,camera);
      }
      tick(performance.now());
      waveUntil=performance.now()+1800;
    }catch(error){setState("idle","Your guide couldn’t load. Please refresh and try again.");}
  }
  function watchAvatar(){
    const overlay=$("builderOverlay");if(!overlay)return;
    observer=new MutationObserver(()=>{if(overlay.classList.contains("open"))void mountAvatar();});
    observer.observe(overlay,{attributes:true,attributeFilter:["class"]});
    if(overlay.classList.contains("open"))void mountAvatar();
  }
  watchAvatar();

  async function loadEngine(){
    if(engine)return engine;if(enginePromise)return enginePromise;
    enginePromise=(async()=>{
      setState("thinking","Getting your guide ready…");
      const webllm=await import("https://esm.run/@mlc-ai/web-llm");
      const workerSource='import { WebWorkerMLCEngineHandler } from "https://esm.run/@mlc-ai/web-llm"; const handler = new WebWorkerMLCEngineHandler(); self.onmessage = msg => handler.onmessage(msg);';
      const worker=new Worker(URL.createObjectURL(new Blob([workerSource],{type:"text/javascript"})),{type:"module"});
      engine=await webllm.CreateWebWorkerMLCEngine(worker,MODEL,{initProgressCallback:p=>{const percent=Number.isFinite(p.progress)?Math.round(p.progress*100):0;setState("thinking",percent>0?"Getting your guide ready · "+percent+"%":"Getting your guide ready…");}});
      return engine;
    })().catch(error=>{enginePromise=null;throw error;});
    return enginePromise;
  }
  function chooseVoice(){
    const voices=window.speechSynthesis?.getVoices?.()||[];
    return voices.find(v=>/^en(-|_)/i.test(v.lang)&&/natural|neural|premium|enhanced/i.test(v.name))||voices.find(v=>/^en(-|_)/i.test(v.lang))||null;
  }
  function speak(text,onEnd){
    caption.textContent=text;
    if(!window.speechSynthesis){waitingForSpeech=false;setState("speaking","Your guide is speaking");onEnd?.();return;}
    window.speechSynthesis.cancel();
    const utterance=new SpeechSynthesisUtterance(text);
    utterance.rate=.96;utterance.pitch=emotion==="happy"?1.08:1.02;utterance.volume=1;
    const voice=chooseVoice();if(voice)utterance.voice=voice;
    utterance.onstart=()=>{setState("speaking","Your guide is speaking");waveUntil=performance.now()+950;};
    utterance.onend=()=>{waitingForSpeech=false;if(!active)return;setState("listening","I’m listening");onEnd?.();if(!finishAfterSpeech&&!paused)startListening();};
    utterance.onerror=()=>{waitingForSpeech=false;if(active&&!paused){setState("listening","I’m listening");onEnd?.();if(!finishAfterSpeech)startListening();}};
    window.speechSynthesis.speak(utterance);
  }
  function makeRecognition(){
    const Recognition=window.SpeechRecognition||window.webkitSpeechRecognition;
    if(!Recognition)throw new Error("Voice input isn’t available in this browser. Try Chrome or Edge.");
    recognition=new Recognition();recognition.lang=navigator.language||"en-US";recognition.continuous=false;recognition.interimResults=false;recognition.maxAlternatives=1;
    recognition.onstart=()=>setState("listening","I’m listening");
    recognition.onresult=event=>{const result=event.results?.[event.resultIndex||0];const text=clean(result?.[0]?.transcript);if(text)void handleAnswer(text);};
    recognition.onerror=event=>{if(event.error==="not-allowed"||event.error==="service-not-allowed"){active=false;start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';setState("idle","Allow microphone access, then tap Try again.");}else if(event.error!=="no-speech"&&active){active=false;start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';setState("idle","I didn’t catch that. Tap Try again.");}};
    recognition.onend=()=>{if(active&&!paused&&!waitingForSpeech&&!finishAfterSpeech)setTimeout(startListening,180);};
  }
  function startListening(){if(!active||paused||waitingForSpeech||finishAfterSpeech||!recognition)return;try{recognition.start();}catch(_){setTimeout(()=>{try{if(active&&!paused)recognition.start();}catch(__){}},300);}}
  async function generateReply(userText){
    waitingForSpeech=true;setState("thinking","Thinking of what to ask next…");
    if(userText)history.push({role:"user",content:userText});
    const messages=[{role:"system",content:systemPrompt},...history];
    if(answers.length>=6)messages.push({role:"user",content:"You now have the six learning details. In one warm, brief response, recap the goal and key details and say you have a learning brief ready to review. Ask no new questions."});
    const result=await engine.chat.completions.create({messages,temperature:.76,max_tokens:96});
    const reply=clean(result.choices?.[0]?.message?.content)||"That sounds good. Tell me a little more about what you’d like to learn.";
    history.push({role:"assistant",content:reply});
    emotion=/great|love|exciting|wonderful|awesome/i.test(reply)?"happy":"curious";
    if(answers.length>=6)finishAfterSpeech=true;
    speak(reply,()=>{if(finishAfterSpeech)showReview();});
  }
  async function handleAnswer(text){
    if(waitingForSpeech||!active)return;
    waitingForSpeech=true;try{recognition?.stop();}catch(_){}
    window.speechSynthesis?.cancel?.();answers.push(text);caption.textContent=text;
    try{await generateReply(text);}catch(_){waitingForSpeech=false;active=false;start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';setState("idle","Your guide paused. Tap Try again to continue.");}
  }
  async function begin(){
    if(active){startListening();return;}
    start.disabled=true;start.innerHTML='<span aria-hidden="true">◌</span> Getting ready…';
    try{
      makeRecognition();
      if(!navigator.gpu)throw new Error("This device can’t run the local guide. Try Chrome or Edge with graphics acceleration on.");
      await loadEngine();active=true;paused=false;finishAfterSpeech=false;emotion="happy";
      pause.hidden=false;finish.hidden=false;start.disabled=true;
      await generateReply("");
    }catch(error){
      active=false;try{recognition?.stop();}catch(_){}
      start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';
      const detail=String(error?.message||"").toLowerCase();
      const message=detail.includes("webgpu")||detail.includes("shader")||detail.includes("feature")?"This device can’t run the local guide. Try Chrome or Edge with graphics acceleration on.":detail.includes("network")||detail.includes("fetch")?"Your guide couldn’t load. Check your connection and try again.":error?.message||"Your guide couldn’t start. Please try again.";
      setState("idle",message);caption.textContent=message;
    }
  }
  function showReview(){
    if(!review||!review.hidden)return;
    active=false;paused=true;finishAfterSpeech=false;try{recognition?.stop();}catch(_){}
    window.speechSynthesis?.cancel?.();stage.hidden=true;review.hidden=false;
    profile.goal=answers[0]||"";profile.goalCategory=classify(profile.goal);
    profile.currentLevel=answers[1]||"";profile.desiredOutcome=answers[2]||"";profile.timeline=answers[3]||"";profile.availableTime=answers[4]||"";profile.preferences=answers[5]||"";
    fields.replaceChildren();
    const labels={goal:"What you want to learn",currentLevel:"Where you’re starting",desiredOutcome:"What success looks like",timeline:"Target timeframe",availableTime:"Time each week",preferences:"Learning preferences",locale:"Language or region",context:"Helpful context"};
    Object.entries(labels).forEach(([key,label])=>{const wrap=document.createElement("label");wrap.className="learning-guide-review-field";const name=document.createElement("span");name.textContent=label;const input=document.createElement(key==="desiredOutcome"||key==="context"?"textarea":"input");input.value=profile[key]||"";input.dataset.key=key;input.maxLength=1200;if(key==="goal")input.required=true;input.addEventListener("input",()=>profile[key]=input.value);wrap.append(name,input);fields.append(wrap);});
    window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
    $("learningGuidePreparePrompt")?.addEventListener("click",()=>document.dispatchEvent(new CustomEvent("learning-guide-ready")),{once:true});
  }
  start.addEventListener("click",()=>void begin());
  pause?.addEventListener("click",()=>{paused=!paused;pause.setAttribute("aria-pressed",String(paused));pause.textContent=paused?"Resume listening":"Pause listening";if(paused){try{recognition?.stop();}catch(_){}}else startListening();});
  finish?.addEventListener("click",()=>{if(answers.length)showReview();else setState("idle","Tell me what you’d like to learn first.");});
  $("learningGuideRestart")?.addEventListener("click",()=>location.reload());
  window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
})();