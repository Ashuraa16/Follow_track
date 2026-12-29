(function(){
  "use strict";
  const stage=document.querySelector("[data-journey-stage]");
  if(!stage)return;
  const nodes=[...stage.querySelectorAll("[data-node]")];
  const explorer=stage.querySelector(".explorer");
  const popover=stage.querySelector("[data-milestone-popover]");
  const title=stage.querySelector("[data-popover-title]");
  const copy=stage.querySelector("[data-popover-copy]");
  const index=stage.querySelector("[data-popover-index]");
  const art=stage.querySelector(".journey-art");
  const reduced=window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const milestones=[
    {title:"Set your direction",copy:"Choose the skill or goal you want to move towards.",x:104,y:486},
    {title:"Build your foundation",copy:"Create the fundamentals that make everything else easier.",x:222,y:402},
    {title:"Practice with purpose",copy:"Turn what you learn into a repeatable habit.",x:302,y:318},
    {title:"Put your skills to work",copy:"Apply your knowledge through practical projects.",x:512,y:194},
    {title:"Reach your destination",copy:"Look back at how far you have come — then choose what is next.",x:634,y:103}
  ];
  let active=2,hideTimer=0;
  function selectNode(i,show){
    const item=milestones[i];if(!item)return;
    active=i;
    nodes.forEach((node,n)=>{node.classList.toggle("is-active",n===i);node.setAttribute("aria-pressed",String(n===i));});
    if(explorer)explorer.setAttribute("transform","translate("+item.x+" "+item.y+")");
    if(title)title.textContent=item.title;
    if(copy)copy.textContent=item.copy;
    if(index)index.textContent=String(i+1).padStart(2,"0")+" / 05";
    if(popover&&show){popover.classList.add("is-visible");window.clearTimeout(hideTimer);hideTimer=window.setTimeout(()=>popover.classList.remove("is-visible"),3200);}
  }
  nodes.forEach((node,i)=>{
    node.addEventListener("mouseenter",()=>selectNode(i,true));
    node.addEventListener("focus",()=>selectNode(i,true));
    node.addEventListener("click",()=>selectNode(i,true));
    node.addEventListener("keydown",event=>{if(event.key==="Enter"||event.key===" "){event.preventDefault();selectNode(i,true);}if(event.key==="ArrowRight"||event.key==="ArrowDown"){event.preventDefault();nodes[(i+1)%nodes.length].focus();}if(event.key==="ArrowLeft"||event.key==="ArrowUp"){event.preventDefault();nodes[(i-1+nodes.length)%nodes.length].focus();}});
  });
  selectNode(active,false);
  if(stage&&window.matchMedia("(hover:hover) and (pointer:fine)").matches&&!reduced){
    stage.addEventListener("pointermove",event=>{
      const rect=stage.getBoundingClientRect(),x=(event.clientX-rect.left)/rect.width-.5,y=(event.clientY-rect.top)/rect.height-.5;
      stage.style.setProperty("--parallax-x",(x*9).toFixed(1)+"px");
      stage.style.setProperty("--parallax-y",(y*7).toFixed(1)+"px");
    });
    stage.addEventListener("pointerleave",()=>{stage.style.setProperty("--parallax-x","0px");stage.style.setProperty("--parallax-y","0px");});
  }
  // Optional Rive enhancement: set window.FOLLOW_PATH_RIVE_ASSET to a licensed .riv URL.
  // The interactive SVG remains the zero-dependency fallback if the asset/runtime is absent.
  async function loadRive(){
    const src=window.FOLLOW_PATH_RIVE_ASSET;
    const canvas=stage.querySelector("[data-rive-canvas]");
    if(!src||!canvas)return;
    try{
      const module=await import("https://cdn.jsdelivr.net/npm/@rive-app/canvas@2.31.3/+esm");
      const Rive=module.Rive;
      if(!Rive)return;
      const instance=new Rive({src,canvas,autoplay:true,autoBind:true,onLoad:()=>{stage.classList.add("has-rive");instance.resizeDrawingSurfaceToCanvas();},onLoadError:()=>stage.classList.remove("has-rive")});
      window.addEventListener("resize",()=>instance.resizeDrawingSurfaceToCanvas(),{passive:true});
      stage.addEventListener("pointerenter",()=>{try{instance.play();}catch(_){}});
    }catch(error){console.info("Follow Path is using its built-in journey animation.",error);}
  }
  void loadRive();

  function updateCtas(){
    const auth=window.FollowTrackAuth;
    if(!auth||typeof auth.getSession!=="function")return;
    auth.getSession().then(({data})=>{
      const signedIn=Boolean(data?.session);
      document.querySelectorAll("[data-hero-primary],[data-bottom-cta]").forEach(link=>{
        link.href=signedIn?"/pages/app/dashboard.html":"/pages/auth/signup.html";
        if(link.matches("[data-hero-primary]"))link.innerHTML=signedIn?'Continue your journey <span aria-hidden="true">↗</span>':'Build your path <span aria-hidden="true">↗</span>';
        else link.innerHTML=signedIn?'Open your workspace <span aria-hidden="true">↗</span>':'Create your learning path <span aria-hidden="true">↗</span>';
      });
    }).catch(()=>{});
  }
  updateCtas();
  window.addEventListener("followtrack:auth",updateCtas);
  document.addEventListener("visibilitychange",()=>{if(!document.hidden)updateCtas();});
})();