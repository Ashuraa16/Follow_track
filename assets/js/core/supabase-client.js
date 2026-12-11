(function () {
  "use strict";
  if (!window.supabase || !window.supabase.createClient) {
    throw new Error("Supabase JS could not be loaded.");
  }
  const config = window.FollowTrackConfig;
  const client = window.supabase.createClient(config.supabaseUrl, config.supabasePublishableKey, {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true
    },
    global: { headers: { "cache-control": "no-store", "pragma": "no-cache" } }
  });
  window.FollowTrackSupabase = Object.freeze({ client });
})();
