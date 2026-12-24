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
  const systemPrompt="You are a kind, playful learning companion in Follow Path. Sound natural, concise, warm, and curious, like a friendly animated mouse companion. Ask one simple question at a time, never sound like a form or checklist, and do not overpraise. You need to learn six things in order: what the learner wants to learn; their current level; what they want to do with it; their target timeframe; how much time they can spend each week; and preferred learning style or constraints. On the first turn, greet briefly and ask what they want to learn. After each answer, acknowledge one detail naturally and ask only for the next missing item. Never ask multiple questions at once. Keep each spoken response under 24 words. Do not mention software, model downloads, providers, privacy policy, or setup.";
  const setState=(state,label)=>{avatar.dataset.state=state;const node=status.lastElementChild;if(node)node.textContent=label;};
  const clean=value=>String(value||"").replace(/\s+/g," ").trim().slice(0,1200);
  const classify=value=>{const x=value.toLowerCase();if(/python|program|coding|software|data|ai|sql|cloud|security/.test(x))return"technology";if(/career|job|role|interview|promotion/.test(x))return"career";if(/exam|certification|certificate|test/.test(x))return"exam";if(/language|spanish|french|english|japanese/.test(x))return"language";return"general";};
  function material(color,roughness=.72,metalness=0){return new T.MeshStandardMaterial({color,roughness,metalness});}
  function sphere(parent,mat,pos,scale){const m=new T.Mesh(new T.SphereGeometry(1,40,28),mat);m.position.set(pos[0],pos[1],pos[2]);m.scale.set(scale[0],scale[1],scale[2]);parent.add(m);return m;}
  function curve(parent,points,radius,mat){const path=new T.CatmullRomCurve3(points.map(p=>new T.Vector3(p[0],p[1],p[2])));const mesh=new T.Mesh(new T.TubeGeometry(path,24,radius,8,false),mat);parent.add(mesh);return mesh;}
  async function mountAvatar(){
    if(renderer||!canvas.isConnected)return;
    try{
      T=await import("https://esm.sh/three@0.186.1");
      const {GLTFLoader}=await import("https://esm.sh/three@0.186.1/examples/jsm/loaders/GLTFLoader.js");
      scene=new T.Scene();
      camera=new T.PerspectiveCamera(32,1,.1,40);camera.position.set(0,1.55,5.6);camera.lookAt(0,1.35,0);
      renderer=new T.WebGLRenderer({canvas,alpha:true,antialias:true,powerPreference:"low-power"});
      renderer.setPixelRatio(Math.min(window.devicePixelRatio||1,1.5));renderer.setClearColor(0x000000,0);renderer.outputColorSpace=T.SRGBColorSpace;
      scene.add(new T.HemisphereLight(0xfff4f6,0x9a83aa,2.2));
      const key=new T.DirectionalLight(0xfff4e8,3);key.position.set(-3,6,6);scene.add(key);
      const rim=new T.DirectionalLight(0xbcc9ff,1.4);rim.position.set(4,3,-4);scene.add(rim);
      const loader=new GLTFLoader();
      // Use the exact user-supplied Pixabay GLB stored in the app's local assets.
      // Do not depend on a third-party model host or its CORS/availability.
      const gltf=await loader.loadAsync("../../assets/models/follow-track-mouse.glb");
      root=gltf.scene;
      const rawBox=new T.Box3().setFromObject(root),rawSize=rawBox.getSize(new T.Vector3());
      // Some downloaded GLBs are Z-up. Normalize orientation before framing.
      if(rawSize.z>rawSize.y*1.15)root.rotation.x=Math.PI/2;
      const box=new T.Box3().setFromObject(root),size=box.getSize(new T.Vector3()),center=box.getCenter(new T.Vector3());
      const scale=2.55/Math.max(size.y,size.z,.01);root.scale.setScalar(scale);
      root.position.set(-center.x*scale,-box.min.y*scale,-center.z*scale);
      scene.add(root);
      let last=performance.now(),greetingUntil=last+2300,wasSpeaking=false;
      const resize=()=>{if(!renderer)return;const r=canvas.getBoundingClientRect();if(!r.width||!r.height)return;renderer.setSize(r.width,r.height,false);camera.aspect=r.width/r.height;camera.updateProjectionMatrix();};
      new ResizeObserver(resize).observe(canvas);resize();
      function tick(now){
        raf=requestAnimationFrame(tick);const dt=Math.min(.05,(now-last)/1000);last=now;
        if(!renderer||!root)return;
        const speaking=avatar.dataset.state==="speaking";
        if(speaking!==wasSpeaking){wasSpeaking=speaking;}
        if(!reduceMotion){
          const greeting=now<greetingUntil;
          const listening=avatar.dataset.state==="listening";
          const thinking=avatar.dataset.state==="thinking";
          const targetYaw=thinking?Math.sin(now*.0011)*.12:listening?Math.sin(now*.0017)*.07:Math.sin(now*.00055)*.035;
          root.rotation.y+=(targetYaw-root.rotation.y)*.06;
          const targetTilt=greeting?Math.sin(now*.009)*.035:speaking?.018:0;
          root.rotation.z+=(targetTilt-root.rotation.z)*.08;
          root.position.y=(-box.min.y*scale)+(Math.sin(now*.0018)*.022)+(greeting?Math.abs(Math.sin(now*.008))*.035:0);
        }
        renderer.render(scene,camera);
      }
      tick(performance.now());
      waveUntil=performance.now()+2200;
    }catch(error){console.error("Learning guide character failed to load",error);setState("idle","Your guide couldn’t load. Please refresh and try again.");}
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
  async function requestGuideReply(messages){
    try{
      const response=await fetch("/api/learning-guide",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({messages})});
      if(response.ok){const data=await response.json();if(data.reply)return clean(data.reply);}
      if(response.status!==404&&response.status!==503)throw new Error("The guide is busy. Please try again.");
    }catch(error){
      if(error?.message==="The guide is busy. Please try again.")throw error;
    }
    const local=await loadEngine();
    const result=await local.chat.completions.create({messages,temperature:.76,max_tokens:96});
    return clean(result.choices?.[0]?.message?.content)||"That sounds good. Tell me a little more about what you’d like to learn.";
  }
  async function generateReply(userText){
    waitingForSpeech=true;setState("thinking","Thinking of what to ask next…");
    if(userText)history.push({role:"user",content:userText});
    const messages=[{role:"system",content:systemPrompt},...history];
    if(answers.length>=6)messages.push({role:"user",content:"You now have the six learning details. In one warm, brief response, recap the goal and key details and say you have a learning brief ready to review. Ask no new questions."});
    const reply=await requestGuideReply(messages);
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
      active=true;paused=false;finishAfterSpeech=false;emotion="happy";
      pause.hidden=false;finish.hidden=false;start.disabled=true;
      waveUntil=performance.now()+2400;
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