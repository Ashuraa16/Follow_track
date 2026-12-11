# Follow Track

## Entry points

- `index.html` — public landing page
- `pages/auth/login.html` — login and password-recovery callback
- `pages/auth/signup.html` — account creation and profile-picture setup
- `pages/auth/forgot-password.html` — password recovery request
- `pages/app/dashboard.html` — protected authenticated dashboard

## Shared application files

- `assets/js/core/config.js` — project and page configuration
- `assets/js/core/supabase-client.js` — centralized Supabase browser client
- `assets/js/core/auth-manager.js` — centralized authentication session subscription
- `assets/js/core/route-guard.js` — public and protected route behavior
- `assets/js/pages/auth-pages.js` — authentication page behavior
- `assets/js/components/public-nav.js` — session-aware public navigation
- `assets/js/components/notifications.js` — shared notifications
- `assets/css/pages/public.css` — shared public/authentication styles

## Local development

Serve the project root over HTTP:

```powershell
python -m http.server 5500 --bind 127.0.0.1
```

Open `http://127.0.0.1:5500/`.

The existing dashboard code, inline styles and Supabase SQL migrations are preserved. Supabase SQL files are stored in `supabase/migrations/` and must be reviewed before any database use.
