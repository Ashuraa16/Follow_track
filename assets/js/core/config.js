const isProductionHost = window.location.hostname === "followpath.vercel.app";
const supabaseEnvironment = isProductionHost
  ? { supabaseUrl: "https://fhgnnmaftduhmojcehfc.supabase.co", supabasePublishableKey: "sb_publishable_xf-ijbxauWk7AScki6madw_4vD_xUZu" }
  : { supabaseUrl: "https://sewrhrxkomlgahtnizxd.supabase.co", supabasePublishableKey: "sb_publishable_hzoRAjBwNNIz5yi8B9WZDQ_HWLBu8hH" };
window.FollowTrackConfig = Object.freeze({
  ...supabaseEnvironment,
  dashboardUrl: "/pages/app/dashboard.html",
  adminUrl: "/pages/admin/index.html",
  landingUrl: "/index.html",
  loginUrl: "/pages/auth/login.html",
  signupUrl: "/pages/auth/signup.html",
  forgotPasswordUrl: "/pages/auth/forgot-password.html"
});
