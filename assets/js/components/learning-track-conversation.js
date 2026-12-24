(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const welcome=$("learningGuideWelcome"), session=$("learningGuideSession"), thread=$("learningGuideThread");
  const composer=$("learningGuideComposer"), answerInput=$("conversationAnswer"), sendButton=$("learningGuideSend");
  const skipButton=$("learningGuideSkip"), finishButton=$("learningGuideFinishNow");
  const progressBar=$("learningGuideProgressBar"), progressLabel=$("learningGuideProgressLabel"), stepCount=$("learningGuideStepCount");
  const review=$("learningGuideReview"), reviewFields=$("learningGuideReviewFields");
  const startButton=$("learningGuideStart"), promptReady=$("learningGuidePreparePrompt");
  if(!welcome||!session||!thread||!composer||!answerInput||!sendButton||!reviewFields) return;

  const profile={goal:"",goalCategory:"",currentLevel:"",desiredOutcome:"",timeline:"",availableTime:"",preferences:"",locale:"",context:""};
  const fields=["goal","currentLevel","desiredOutcome","schedule","preferences"];
  const messages=[];
  let fieldIndex=0, active=false, reviewed=false;
  const skipped=new Set();
  const labelMap={goal:"Your goal",currentLevel:"Where you’re starting",desiredOutcome:"What you want to do",timeline:"Target timeframe",availableTime:"Time each week",preferences:"Learning preferences",locale:"Language or region",context:"Useful context"};
  const clean=v=>String(v||"").replace(/\s+/g," ").trim();

  function classifyGoal(text){
    const t=text.toLowerCase();
    const tests=[["technology","\\b(programming|software|coding|developer|data|ai|cloud|cybersecurity|engineering|api|sql)\\b"],["career","\\b(job|career|role|interview|promotion|freelanc)\\b"],["exam","\\b(exam|certification|certificate|upsc|ssc|gate|cat|jee|neet|test)\\b"],["creative","\\b(design|writing|music|art|video|photography|creative)\\b"],["language","\\b(language|spanish|french|english|japanese|speaking)\\b"]];
    for(const [name,pattern] of tests) if(new RegExp(pattern,"i").test(t)) return name;
    return "general";
  }
  function inferFromGoal(){
    const goal=profile.goal;
    if(!goal) return;
    const level=goal.match(/\b(beginner|intermediate|advanced|expert|no experience|starting from scratch|know the basics|familiar with|comfortable with)\b/i);
    if(level) profile.currentLevel=level[0];
    const outcome=goal.match(/\b(?:so i can|so that i can|to be able to|my goal is to|success looks like)\s+(.+)/i);
    if(outcome) profile.desiredOutcome=clean(outcome[1]).replace(/[.!?]+$/,"");
  }
  function nextField(){
    if(!profile.goal) return "goal";
    if(!profile.currentLevel&&!skipped.has("currentLevel")) return "currentLevel";
    if(!profile.desiredOutcome&&!skipped.has("desiredOutcome")) return "desiredOutcome";
    if(!profile.timeline&&!profile.availableTime&&!skipped.has("schedule")) return "schedule";
    if(!profile.preferences&&!profile.locale&&!profile.context&&!skipped.has("preferences")) return "preferences";
    return "";
  }
  function question(field){
    return {
      goal:"First, what would you love to learn or be able to do? A rough idea is a great place to start.",
      currentLevel:"What have you already tried or learned in this area? “I’m new to it” is a perfectly good answer.",
      desiredOutcome:"Picture the finish line: what would you like to make, pass, understand, or do with this skill?",
      schedule:"Do you have a target date or a rough amount of time you could give this each week? Either one is useful; you can skip both.",
      preferences:"Anything that would help this feel like your path—how you like to learn, language or region, or context I should know?"
    }[field];
  }
  function avatar(){
    const el=document.createElement("span");el.className="learning-guide-message-avatar";el.setAttribute("aria-hidden","true");
    el.innerHTML='<span class="guide-face"><i></i><i></i><b></b></span>';return el;
  }
  function addMessage(role,content){
    messages.push({role,content:clean(content).slice(0,1600)});
    const row=document.createElement("div");row.className="learning-guide-message "+(role==="user"?"is-user":"is-agent");
    if(role==="assistant") row.appendChild(avatar());
    const bubble=document.createElement("div");bubble.className="learning-guide-message-bubble";
    const label=document.createElement("div");label.className="learning-guide-message-label";label.textContent=role==="user"?"YOU":"YOUR GUIDE";
    const body=document.createElement("p");body.className=role==="user"?"learning-guide-answer":"learning-guide-help";body.textContent=content;
    bubble.append(label,body);row.appendChild(bubble);thread.appendChild(row);
    requestAnimationFrame(()=>{thread.scrollTop=thread.scrollHeight;});
  }
  function updateProgress(){
    const filled=["goal","currentLevel","desiredOutcome"].filter(key=>Boolean(profile[key])).length;
    const pct=reviewed?100:Math.min(88,filled/3*88);
    if(progressBar) progressBar.style.width=pct+"%";
    if(progressLabel) progressLabel.textContent=reviewed?"Brief ready to review":"A few quick questions · skip anything";
    if(stepCount) stepCount.textContent=reviewed?"REVIEW":"QUESTION "+Math.min(fieldIndex+1,5);
    if(finishButton) finishButton.hidden=!profile.goal||reviewed;
  }
  function showQuestion(){
    const field=nextField();
    if(!field){showReview();return;}
    fieldIndex=fields.indexOf(field);
    addMessage("assistant",question(field));
    answerInput.placeholder=field==="goal"?"A skill, project, role, exam…":"A short answer is plenty…";
    updateProgress();
  }
  function capture(field,value){
    const v=clean(value);
    if(field==="goal"){profile.goal=v;profile.goalCategory=classifyGoal(v);inferFromGoal();}
    else if(field==="currentLevel"){profile.currentLevel=v;skipped.delete(field);}
    else if(field==="desiredOutcome"){profile.desiredOutcome=v;skipped.delete(field);}
    else if(field==="schedule"){
      if(/^(no|none|not sure|skip|n\\/a)$/i.test(v)){skipped.add("schedule");return;}
      if(/\b(week|weekly|hours?|minutes?|days? per)\b/i.test(v))profile.availableTime=v;
      if(/\b(by|before|in \d+|this year|next year|deadline|month|date|exam|summer|winter)\b/i.test(v))profile.timeline=v;
      if(!profile.availableTime&&!profile.timeline)profile.timeline=v;
    } else if(field==="preferences"){profile.preferences=v;skipped.delete(field);}
    const map={goal:"simpleTrackIdea",currentLevel:"simpleLevel",desiredOutcome:"simpleGoal",preferences:"simpleRewardPreference"};
    Object.entries(map).forEach(([key,id])=>{const input=$(id);if(input)input.value=profile[key]||"";});
  }
  function showReview(){
    active=false;reviewed=true;session.hidden=true;review.hidden=false;
    reviewFields.replaceChildren();
    const keys=["goal","currentLevel","desiredOutcome","timeline","availableTime","preferences","locale","context"];
    keys.forEach(key=>{
      const wrap=document.createElement("label");wrap.className="learning-guide-review-field"+(key==="goal"?" is-required":"");
      const title=document.createElement("span");title.textContent=labelMap[key]+(key==="goal"?" · required":" · optional");
      const input=document.createElement(key==="goal"||key==="desiredOutcome"||key==="preferences"||key==="context"?"textarea":"input");
      if(input.tagName==="TEXTAREA")input.rows=key==="goal"?2:1;
      input.name=key;input.maxLength=key==="goal"?500:1200;input.value=profile[key]||"";
      input.placeholder=key==="goal"?"Describe the goal you want to work toward":"Add a detail, or leave this blank";
      input.addEventListener("input",()=>{profile[key]=clean(input.value);if(key==="goal")profile.goalCategory=classifyGoal(profile.goal);});
      wrap.append(title,input);reviewFields.appendChild(wrap);
    });
    addMessage("assistant","That’s a lovely starting point. Here’s the brief I’ll pass into your prompt. You can edit it before we continue.");
    updateProgress();
    review.querySelector('[name="goal"]')?.focus();
  }
  function backToConversation(){
    reviewed=false;review.hidden=true;session.hidden=false;active=true;
    const pending=nextField();\n    if(!pending){skipped.delete("preferences");profile.preferences="";profile.locale="";profile.context="";}\n    addMessage("assistant","Sure—let’s carry on. "+question(nextField()||"preferences"));
    updateProgress();answerInput.focus();
  }
  function start(){
    Object.keys(profile).forEach(key=>profile[key]="");
    messages.length=0;thread.replaceChildren();fieldIndex=0;active=true;reviewed=false;
    welcome.hidden=true;review.hidden=true;session.hidden=false;composer.hidden=false;
    showQuestion();answerInput.focus();
  }
  function submit(event){
    event?.preventDefault();if(!active)return;
    const value=clean(answerInput.value);
    if(!value){answerInput.focus();return;}
    const field=nextField();addMessage("user",value);capture(field,value);answerInput.value="";
    const upcoming=nextField();
    if(upcoming){window.setTimeout(showQuestion,150);}
    else showReview();
  }
  function skip(){
    if(!active)return;
    const field=nextField();
    if(field==="goal"){addMessage("assistant","Your goal is the one thing I need. It can be broad for now—what’s on your mind?");answerInput.focus();return;}
    if(field==="currentLevel"){skipped.add(field);}
    if(field==="desiredOutcome"){skipped.add(field);}
    if(field==="schedule"){profile.timeline="";profile.availableTime="";skipped.add(field);}
    if(field==="preferences"){profile.preferences="";profile.locale="";profile.context="";skipped.add(field);}
    showQuestion();
  }
  function prepare(){
    const goalInput=reviewFields.querySelector('[name="goal"]');
    profile.goal=clean(goalInput?.value);
    if(!profile.goal){goalInput?.setCustomValidity("Please add a learning goal.");goalInput?.reportValidity();goalInput?.focus();goalInput?.setCustomValidity("");return;}
    reviewFields.querySelectorAll("[name]").forEach(input=>profile[input.name]=clean(input.value));
    profile.goalCategory=classifyGoal(profile.goal);
    Object.entries({goal:"simpleTrackIdea",currentLevel:"simpleLevel",desiredOutcome:"simpleGoal",preferences:"simpleRewardPreference"}).forEach(([key,id])=>{if($(id))$(id).value=profile[key]||"";});
    document.dispatchEvent(new CustomEvent("learning-guide-ready"));
  }
  function reset(){
    active=false;reviewed=false;skipped.clear();Object.keys(profile).forEach(key=>profile[key]="");
    messages.length=0;thread.replaceChildren();answerInput.value="";
    session.hidden=true;review.hidden=true;welcome.hidden=false;updateProgress();
  }
  startButton?.addEventListener("click",start);
  composer.addEventListener("submit",submit);
  skipButton?.addEventListener("click",skip);
  finishButton?.addEventListener("click",showReview);
  promptReady?.addEventListener("click",prepare);
  $("learningGuideReturn")?.addEventListener("click",backToConversation);
  $("learningGuideRestart")?.addEventListener("click",()=>{review.hidden=true;session.hidden=true;welcome.hidden=false;active=false;reviewed=false;});
  $("builderClose")?.addEventListener("click",reset);
  $("builderOverlay")?.addEventListener("click",e=>{if(e.target===$("builderOverlay"))reset();});
  answerInput.addEventListener("keydown",e=>{if((e.ctrlKey||e.metaKey)&&e.key==="Enter"){e.preventDefault();submit(e);}});
  window.addEventListener("pagehide",()=>{active=false;});
  window.FollowTrackLearningGuide=Object.freeze({start,reset,finish:showReview,getProfile:()=>({...profile})});
  updateProgress();
})();