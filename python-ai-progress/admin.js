import { createClient } from "https://esm.sh/@supabase/supabase-js@2.95.0";

const SUPABASE_URL="https://fhgnnmaftduhmojcehfc.supabase.co";
const SUPABASE_KEY="sb_publishable_xf-ijbxauWk7AScki6madw_4vD_xUZu";
const FUNCTION_URL=SUPABASE_URL+"/functions/v1/python-progress";
const supabase=createClient(SUPABASE_URL,SUPABASE_KEY);
const $=id=>document.getElementById(id);
let lastStatus=null;

function toast(msg){const el=$("toast");el.textContent=msg;el.classList.add("show");clearTimeout(toast.timer);toast.timer=setTimeout(()=>el.classList.remove("show"),4000)}
function status(id,msg){$(id).textContent=msg}
async function callApi(action,payload={}){
  const {data:{session}}=await supabase.auth.getSession();
  if(!session?.access_token)throw new Error("Please sign in again.");
  const res=await fetch(FUNCTION_URL,{
    method:"POST",
    headers:{"Content-Type":"application/json","apikey":SUPABASE_KEY,"Authorization":"Bearer "+session.access_token},
    body:JSON.stringify({action,...payload})
  });
  const result=await res.json().catch(()=>({error:"Unexpected server response"}));
  if(!res.ok||result.error)throw new Error(result.error||("Request failed ("+res.status+")"));
  return result;
}
function showSignedIn(on){
  $("login-panel").classList.toggle("hidden",on);
  $("admin-panel").classList.toggle("hidden",!on);
}
async function refreshStatus(){
  const result=await callApi("admin-status");lastStatus=result;
  status("sync-state",result.connected?(result.webhook_verified?"Notion connected · webhook verified":"Notion connected · webhook waiting for verification"):"Notion is not connected");
  status("sync-detail",result.config?.last_webhook_at?"Last Notion event: "+new Date(result.config.last_webhook_at).toLocaleString("en-IN"):"No webhook event received yet.");
  $("webhook-setup").classList.toggle("hidden",!result.connected);
  if(result.webhook_url)$("webhook-url").textContent=result.webhook_url;
  $("verification-token").textContent=result.verification_token||"Waiting for Notion's first verification request…";
  $("copy-verification").disabled=!result.verification_token;
  if(result.share){
    $("display-name-input").value=result.share.display_name||"Dikshant";
    $("headline-input").value=result.share.headline||"";
    $("x-handle-input").value=result.share.x_handle||"";
    $("public-toggle").checked=!!result.share.is_public;
  }
  $("last-sync-box").textContent=result.last_sync
    ? (result.last_sync.success?"Last sync succeeded":"Last sync failed")+": "+new Date(result.last_sync.completed_at||result.last_sync.started_at).toLocaleString("en-IN")+
      " · "+result.last_sync.topics_upserted+" topics · "+result.last_sync.weeks_upserted+" weeks · "+result.last_sync.projects_upserted+" projects"+
      (result.last_sync.error_text?" · "+result.last_sync.error_text:"")
    :"No sync has run yet.";
  return result;
}
$("login-form").addEventListener("submit",async e=>{
  e.preventDefault();status("login-status","Signing in…");
  const identifier=$("email").value.trim();
  let data,error;
  try{
    if(identifier.includes("@")){
      const result=await supabase.auth.signInWithPassword({email:identifier,password:$("password").value});
      data=result.data;error=result.error;
    }else{
      const result=await supabase.functions.invoke("username-auth",{body:{username:identifier,password:$("password").value}});
      if(result.error)throw result.error;
      if(!result.data?.session)throw new Error("Username sign-in did not return a valid session.");
      const sessionResult=await supabase.auth.setSession({access_token:result.data.session.access_token,refresh_token:result.data.session.refresh_token});
      data=sessionResult.data;error=sessionResult.error;
    }
  }catch(authError){status("login-status",authError.message||"Sign-in failed.");return;}
  if(error){status("login-status",error.message);return;}
  try{await callApi("admin-status");showSignedIn(true);await refreshStatus();status("login-status","");toast("Signed in.");}
  catch(err){await supabase.auth.signOut();showSignedIn(false);status("login-status",err.message);}
});
$("sign-out").addEventListener("click",async()=>{await supabase.auth.signOut();showSignedIn(false);});
$("notion-form").addEventListener("submit",async e=>{
  e.preventDefault();const token=$("notion-token").value.trim();
  if(!token)return;
  status("notion-status","Verifying Notion integration and running initial sync…");
  const button=e.submitter;button.disabled=true;
  try{
    const result=await callApi("setup-notion",{notionToken:token});
    $("notion-token").value="";
    status("notion-status",result.message+(result.initial_sync?.ok?" Initial import: "+result.initial_sync.topics+" topics, "+result.initial_sync.weeks+" weeks, "+result.initial_sync.projects+" projects.": " Initial sync could not complete: "+(result.initial_sync?.error||"unknown error")));
    await refreshStatus();
    toast("Notion integration token stored securely.");
  }catch(err){status("notion-status",err.message);$("notion-token").value="";}
  finally{button.disabled=false;}
});
$("refresh-status").addEventListener("click",async()=>{
  try{await refreshStatus();toast("Connection status refreshed.");}
  catch(err){status("sync-state",err.message);}
});
$("sync-now").addEventListener("click",async()=>{
  const button=$("sync-now");button.disabled=true;status("sync-state","Syncing Notion databases…");
  try{
    const result=await callApi("sync-now");
    status("sync-state","Sync complete · "+result.topics+" topics · "+result.weeks+" weeks · "+result.projects+" projects");
    await refreshStatus();toast("Progress synced from Notion.");
  }catch(err){status("sync-state","Sync failed: "+err.message);toast(err.message);}
  finally{button.disabled=false;}
});
$("share-form").addEventListener("submit",async e=>{
  e.preventDefault();status("share-status","Saving…");
  try{
    await callApi("update-share",{
      display_name:$("display-name-input").value.trim(),
      x_handle:$("x-handle-input").value.trim(),
      headline:$("headline-input").value.trim(),
      is_public:$("public-toggle").checked
    });
    status("share-status","Public profile saved.");
    toast("Public profile updated.");
  }catch(err){status("share-status",err.message);}
});
$("session-date").value=new Date().toISOString().slice(0,10);
$("session-form").addEventListener("submit",async e=>{
  e.preventDefault();status("session-status","Saving session…");
  try{
    const result=await callApi("log-session",{
      session_date:$("session-date").value,
      duration_minutes:Number($("session-minutes").value),
      area:$("session-area").value,
      title:$("session-title").value.trim(),
      private_notes:$("session-notes").value,
      is_public:$("session-public").checked
    });
    $("session-title").value="";$("session-notes").value="";
    status("session-status","Session saved. "+(result.session.is_public?"It will appear in the public study journal.":"It is private and will not appear publicly."));
    toast("Study session logged.");
  }catch(err){status("session-status",err.message);}
});
$("copy-webhook").addEventListener("click",async()=>{try{await navigator.clipboard.writeText($("webhook-url").textContent);toast("Webhook URL copied.");}catch{toast("Clipboard unavailable — select and copy the URL.");}});
$("copy-verification").addEventListener("click",async()=>{try{await navigator.clipboard.writeText($("verification-token").textContent);toast("Verification token copied.");}catch{toast("Clipboard unavailable — select and copy the token.");}});
supabase.auth.onAuthStateChange((_event,session)=>{
  // Defer authenticated API calls until after the auth-state callback releases Supabase's internal lock.
  queueMicrotask(async()=>{
    if(session){
      try{await callApi("admin-status");showSignedIn(true);await refreshStatus();}
      catch{await supabase.auth.signOut();showSignedIn(false);}
    }else showSignedIn(false);
  });
});
(async()=>{
  const {data:{session}}=await supabase.auth.getSession();
  if(session){
    try{await callApi("admin-status");showSignedIn(true);await refreshStatus();}
    catch{await supabase.auth.signOut();showSignedIn(false);}
  }
})();
