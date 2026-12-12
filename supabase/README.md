# Feedback database (Supabase)

Yapper's Send Feedback saves each message in a Supabase table. The dashboard at
mightystar.org/dashboard/ (mighty_star_web) shows them to the developer only.

1. Create a free account at supabase.com → New project (any name, e.g. "yapper"; pick a
   region near you; save the database password somewhere safe).
2. SQL Editor → New query: paste `feedback.sql`, change `you@example.com` (2 places) to your
   email, Run.
3. Authentication → Users → Add user → Create new user: the same email and a password.
   That's your dashboard sign-in. Then Authentication → Sign In / Providers: turn off
   "Allow new users to sign up", so nobody else can make an account.
4. Project Settings → API Keys: copy the **publishable** key (`sb_publishable_…`), or the
   legacy **anon public** key; and from Project Settings → Data API, the **Project URL**.
   Both are safe to ship: that key can only add feedback.
5. Put them in `native/Info.plist` (`YapperSupabaseURL`, `YapperSupabaseKey`) and in
   mighty_star_web `dashboard/index.html` (`SUPABASE_URL`, `SUPABASE_ANON_KEY`).

Never put the secret or `service_role` key in the app or the website.
