import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://followpath.vercel.app",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const reply = (status:number, body:Record<string,unknown>) => new Response(JSON.stringify(body), {
  status, headers:{...corsHeaders,"Content-Type":"application/json","Cache-Control":"no-store"}
});
Deno.serve(async (req:Request) => {
  if (req.method==="OPTIONS") return new Response("ok",{headers:corsHeaders});
  if (req.method!=="POST") return reply(405,{message:"Method not allowed"});
  if ((req.headers.get("origin")||"")!=="https://followpath.vercel.app") return reply(403,{message:"This app address is not allowed."});

  const supabaseUrl=Deno.env.get("SUPABASE_URL")||"";
  const anonKey=Deno.env.get("SUPABASE_ANON_KEY")||"";
  const auth=req.headers.get("Authorization")||"";
  const supabase=createClient(supabaseUrl,anonKey,{global:{headers:{Authorization:auth}}});
  const {data:{user},error}=await supabase.auth.getUser();
  if(error||!user) return reply(401,{message:"Please sign in to start your voice guide."});

  const apiKey=Deno.env.get("ASSISTANTCORE_API_KEY");
  if(!apiKey) return reply(503,{message:"The 3D voice guide is waiting for its secure voice-service setup."});
  const apiUrl=(Deno.env.get("ASSISTANTCORE_API_URL")||"https://api.assistantcore.com").replace(/\/$/,"");
  try {
    const upstream=await fetch(apiUrl+"/v1/voice/sessions",{
      method:"POST",
      headers:{Authorization:"Bearer "+apiKey,"Content-Type":"application/json"},
      body:JSON.stringify({
        external_user_id:"followpath-session-"+crypto.randomUUID(),
        mode:"standard",
        turn_detection:"server_vad",
        max_session_seconds:90,
        input_audio_format:{codec:"pcm_s16le",sample_rate_hz:16000,channels:1},
        output_audio_format:{codec:"pcm_s16le",sample_rate_hz:24000,channels:1},
        emotion:true
      }),
      signal:AbortSignal.timeout(8000)
    });
    const payload=await upstream.json().catch(()=>({}));
    if(!upstream.ok) {
      if(upstream.status===429) return reply(429,{message:"The free voice allowance is busy right now. Try again later."});
      return reply(502,{message:"The voice service could not start this session. Please try again later."});
    }
    if(typeof payload.token!=="string"||typeof payload.websocket_url!=="string") return reply(502,{message:"The voice service returned an incomplete session."});
    return reply(200,{token:payload.token,websocketUrl:payload.websocket_url,expiresAt:payload.expires_at||null});
  } catch(_error) {
    return reply(502,{message:"The voice service is temporarily unavailable. Please try again later."});
  }
});