(() => {
  "use strict";
  const $=id=>document.getElementById(id);
  const stage=$("voiceGuideStage"),avatar=$("voiceGuideAvatar");
  const start=$("learningGuideStart"),pause=$("voiceGuideMute"),finish=$("voiceGuideFinish");
  const status=$("voiceGuideStatus"),caption=$("voiceGuideCaption");
  const review=$("learningGuideReview"),fields=$("learningGuideReviewFields");
  if(!stage||!avatar||!start||!status||!caption||!fields)return;

  const MODEL="Qwen2.5-0.5B-Instruct-q4f16_1-MLC";
  const profile={goal:"",goalCategory:"general",currentLevel:"",desiredOutcome:"",timeline:"",availableTime:"",preferences:"",locale:"",context:""};
  const answers=[];
  let engine=null,enginePromise=null,recognition=null,active=false,paused=false,waitingForSpeech=false,finishAfterSpeech=false;
  const history=[];
  const systemPrompt="You are a kind, playful learning companion in Follow Path. Sound natural, concise, warm, and curious, like a friendly animated bunny. Ask one simple question at a time, never sound like a form or checklist, and do not overpraise. You need to learn six things in order: what the learner wants to learn; their current level; what they want to do with it; their target timeframe; how much time they can spend each week; and preferred learning style or constraints. On the first turn, greet briefly and ask what they want to learn. After each answer, acknowledge one detail naturally and ask only for the next missing item. Never ask multiple questions at once. Keep each spoken response under 24 words. Do not mention software, model downloads, providers, privacy policy, or setup.";
  function setState(state,label){avatar.dataset.state=state;const target=status.lastElementChild;if(target)target.textContent=label;}
  function clean(value){return String(value||"").replace(/\s+/g," ").trim().slice(0,1200);}
  function classify(value){const x=value.toLowerCase();if(/python|program|coding|software|data|ai|sql|cloud|security/.test(x))return"technology";if(/career|job|role|interview|promotion/.test(x))return"career";if(/exam|certification|certificate|test/.test(x))return"exam";if(/language|spanish|french|english|japanese/.test(x))return"language";return"general";}
  async function loadEngine(){
    if(engine)return engine;if(enginePromise)return enginePromise;
    enginePromise=(async()=>{
      setState("thinking","Getting your guide ready…");
      const webllm=await import("https://esm.run/@mlc-ai/web-llm");
      const workerSource='import { WebWorkerMLCEngineHandler } from "https://esm.run/@mlc-ai/web-llm"; const handler = new WebWorkerMLCEngineHandler(); self.onmessage = msg => handler.onmessage(msg);';
      const blobUrl=URL.createObjectURL(new Blob([workerSource],{type:"text/javascript"}));
      const worker=new Worker(blobUrl,{type:"module"});
      engine=await webllm.CreateWebWorkerMLCEngine(worker,MODEL,{initProgressCallback:p=>{const percent=Number.isFinite(p.progress)?Math.round(p.progress*100):0;setState("thinking",percent>0?"Getting your guide ready · "+percent+"%":"Getting your guide ready…");}});
      start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Start chatting';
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
    utterance.rate=.96;utterance.pitch=1.12;utterance.volume=1;
    const voice=chooseVoice();if(voice)utterance.voice=voice;
    utterance.onstart=()=>setState("speaking","Your guide is speaking");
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
    recognition.onerror=event=>{if(event.error==="not-allowed"||event.error==="service-not-allowed"){active=false;start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';setState("idle","Allow microphone access, then tap Try again.");}else if(event.error!=="no-speech"&&active){setState("idle","I didn’t catch that. Tap Try again.");active=false;start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';}};
    recognition.onend=()=>{if(active&&!paused&&!waitingForSpeech&&!finishAfterSpeech)setTimeout(startListening,180);};
  }
  function startListening(){
    if(!active||paused||waitingForSpeech||finishAfterSpeech||!recognition)return;
    try{recognition.start();}catch(_){setTimeout(()=>{try{if(active&&!paused)recognition.start();}catch(__){}},300);}
  }
  async function generateReply(userText){
    waitingForSpeech=true;setState("thinking","Thinking of what to ask next…");
    if(userText)history.push({role:"user",content:userText});
    const messages=[{role:"system",content:systemPrompt},...history];
    if(answers.length>=6)messages.push({role:"user",content:"You now have the six learning details. In one warm, brief response, recap the goal and key details and say you have a learning brief ready to review. Ask no new questions."});
    const result=await engine.chat.completions.create({messages,temperature:.76,max_tokens:96});
    const reply=clean(result.choices?.[0]?.message?.content)||"That sounds good. Tell me a little more about what you’d like to learn.";
    history.push({role:"assistant",content:reply});
    if(answers.length>=6)finishAfterSpeech=true;
    speak(reply,()=>{if(finishAfterSpeech)showReview();});
  }
  async function handleAnswer(text){
    if(waitingForSpeech||!active)return;
    waitingForSpeech=true;try{recognition?.stop();}catch(_){}
    if(window.speechSynthesis)window.speechSynthesis.cancel();
    answers.push(text);
    caption.textContent=text;
    try{await generateReply(text);}catch(_){waitingForSpeech=false;active=false;start.disabled=false;setState("idle","Your guide paused. Tap Start chatting to try again.");}
  }
  async function begin(){
    if(active){startListening();return;}
    start.disabled=true;start.innerHTML='<span aria-hidden="true">◌</span> Getting ready…';
    try{
      makeRecognition();
      if(!navigator.gpu)throw new Error("This device can’t run the local guide. Try Chrome or Edge with graphics acceleration on.");
      await loadEngine();
      active=true;paused=false;finishAfterSpeech=false;
      pause.hidden=false;finish.hidden=false;
      start.disabled=true;start.innerHTML='<span aria-hidden="true">◉</span> Listening…';
      await generateReply("");
      start.disabled=true;
    }catch(error){
      active=false;try{recognition?.stop();}catch(_){};
      start.disabled=false;start.innerHTML='<span aria-hidden="true">◉</span> Try again';
      const detail=String(error?.message||"").toLowerCase();const message=detail.includes("webgpu")||detail.includes("shader")||detail.includes("feature")?"This device can’t run the local guide. Try Chrome or Edge with graphics acceleration on.":detail.includes("network")||detail.includes("fetch")?"Your guide couldn’t load. Check your connection and try again.":"Your guide couldn’t start. Please try again.";setState("idle",message);
      caption.textContent=message;
    }
  }
  function showReview(){
    if(!review||!review.hidden)return;
    active=false;paused=true;finishAfterSpeech=false;
    try{recognition?.stop();}catch(_){}
    window.speechSynthesis?.cancel?.();
    stage.hidden=true;review.hidden=false;
    profile.goal=answers[0]||"";profile.goalCategory=classify(profile.goal);
    profile.currentLevel=answers[1]||"";profile.desiredOutcome=answers[2]||"";
    profile.timeline=answers[3]||"";profile.availableTime=answers[4]||"";profile.preferences=answers[5]||"";
    fields.replaceChildren();
    const labels={goal:"What you want to learn",currentLevel:"Where you’re starting",desiredOutcome:"What success looks like",timeline:"Target timeframe",availableTime:"Time each week",preferences:"Learning preferences",locale:"Language or region",context:"Helpful context"};
    Object.entries(labels).forEach(([key,label])=>{const wrap=document.createElement("label");wrap.className="learning-guide-review-field";const name=document.createElement("span");name.textContent=label;const input=document.createElement(key==="desiredOutcome"||key==="context"?"textarea":"input");input.value=profile[key]||"";input.dataset.key=key;input.maxLength=1200;if(key==="goal")input.required=true;input.addEventListener("input",()=>profile[key]=input.value);wrap.append(name,input);fields.append(wrap);});
    window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
    $("learningGuidePreparePrompt")?.addEventListener("click",()=>document.dispatchEvent(new CustomEvent("learning-guide-ready")),{once:true});
  }
  start.addEventListener("click",()=>void begin());
  pause?.addEventListener("click",()=>{paused=!paused;pause.setAttribute("aria-pressed",String(paused));pause.textContent=paused?"Resume listening":"Pause listening";if(paused){try{recognition?.stop();}catch(_){}}else startListening();});
  finish?.addEventListener("click",()=>{if(answers.length)showReview();else{setState("idle","Tell me what you’d like to learn first.");}});
  $("learningGuideRestart")?.addEventListener("click",()=>location.reload());
  window.FollowTrackLearningGuide={getProfile:()=>({...profile})};
})();