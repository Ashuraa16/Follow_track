import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "https://followpath.vercel.app",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (status:number, body:Record<string,unknown>) => new Response(JSON.stringify(body), {status, headers:{...cors,"Content-Type":"application/json","Cache-Control":"no-store"}});
Deno.serve(async (req:Request) => {
  if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
  if(req.method!=="POST") return json(405,{message:"Method not allowed"});
  const origin=req.headers.get("origin") || "";
  if(origin!=="https://followpath.vercel.app" && !/^https:\/\/[a-z0-9-]+-followpath\.vercel\.app$/i.test(origin)) return json(403,{message:"This app address is not allowed."});
  const auth=req.headers.get("Authorization") || "";
  const supabaseUrl=Deno.env.get("SUPABASE_URL") || "";
  const anon=Deno.env.get("SUPABASE_ANON_KEY") || "";
  const client=createClient(supabaseUrl,anon,{global:{headers:{Authorization:auth}}});
  const {data:{user},error:authError}=await client.auth.getUser();
  if(authError || !user) return json(401,{message:"Please sign in to start the voice guide."});
  const apiKey=Deno.env.get("GEMINI_API_KEY");
  if(!apiKey) return json(503,{message:"Voice guide setup is not complete yet. Please try again later."});
  try {
    const created=await fetch("https://generativelanguage.googleapis.com/v1beta/interactions",{
      method:"POST",
      headers:{"Content-Type":"application/json","x-goog-api-key":apiKey},
      body:JSON.stringify({
        model:"gemini-live-1",
        store:false,
        system_instruction:"You are the warm, concise voice guide inside Follow Path. Speak naturally and with friendly energy, not like a form. Ask one question at a time, respond to the learner's actual answer, and collect a clear learning goal, current level, desired outcome, timeline or weekly availability, and preferences/context. Do not fabricate personal facts or overpraise. Keep questions short. If some fields are missing, prioritize goal, current level, and desired outcome; timeline and preferences are optional. Once you understand the goal, reflect it back in one short sentence and ask if it sounds right. Then call complete_learning_brief with all information the user shared. The tool call ends the intake.",
        generation_config:{response_modalities:["AUDIO"],speech_config:[{voice:"Fola",language:"en-US"}],thinking_level:"minimal"},
        tools:[{function_declarations:[{name:"complete_learning_brief",description:"Finish the intake and return the learner's confirmed learning brief.",parameters:{type:"OBJECT",properties:{goal:{type:"STRING"},goalCategory:{type:"STRING"},currentLevel:{type:"STRING"},desiredOutcome:{type:"STRING"},timeline:{type:"STRING"},availableTime:{type:"STRING"},preferences:{type:"STRING"},locale:{type:"STRING"},context:{type:"STRING"}},required:["goal"]}}}]
      })
    });
    if(!created.ok) return json(502,{message:"The free voice service is unavailable right now. Please try again shortly."});
    const interaction=await created.json();
    const id=interaction.id || interaction.interaction_id;
    if(!id) return json(502,{message:"The voice service did not start a session."});
    const tokenRes=await fetch("https://generativelanguage.googleapis.com/v1beta/interactions/"+encodeURIComponent(id)+"/auth_tokens",{
      method:"POST",headers:{"Content-Type":"application/json","x-goog-api-key":apiKey},
      body:JSON.stringify({uses:1,expire_time:new Date(Date.now()+10*60*1000).toISOString()})
    });
    if(!tokenRes.ok) return json(502,{message:"The free voice service could not authorize this session."});
    const token=await tokenRes.json();
    const authToken=token.auth_token || token.token;
    if(!authToken) return json(502,{message:"The voice service did not return a session token."});
    return json(200,{interactionId:id,authToken});
  } catch(_error) {
    return json(502,{message:"The free voice service is unavailable right now. Please try again shortly."});
  }
});