-- Yapper feedback: run once in Supabase → SQL Editor → New query → Run.
-- Before running, replace you@example.com (near the bottom) with the email you'll sign in
-- to the dashboard with. The app can only ADD feedback; only that account can READ it.

create table if not exists public.feedback (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  kind        text not null check (kind in ('bug', 'idea', 'other')),
  message     text not null check (char_length(message) between 1 and 5000),
  app_version text not null default '' check (char_length(app_version) <= 40),
  build       text not null default '' check (char_length(build) <= 40),
  os_version  text not null default '' check (char_length(os_version) <= 120),
  machine     text not null default '' check (char_length(machine) <= 60),
  log         text check (char_length(log) <= 60000)
);

create index if not exists feedback_created_at on public.feedback (created_at desc);

alter table public.feedback enable row level security;

-- Anyone with the app's public key may add a row, and nothing else: no reading, editing or deleting.
drop policy if exists "app can add feedback" on public.feedback;
create policy "app can add feedback" on public.feedback
  for insert to anon, authenticated
  with check (true);

-- Only the developer's own account can read feedback (the dashboard).
drop policy if exists "developer can read feedback" on public.feedback;
create policy "developer can read feedback" on public.feedback
  for select to authenticated
  using ((auth.jwt() ->> 'email') = 'you@example.com');

-- ...and delete it, from the dashboard.
drop policy if exists "developer can delete feedback" on public.feedback;
create policy "developer can delete feedback" on public.feedback
  for delete to authenticated
  using ((auth.jwt() ->> 'email') = 'you@example.com');

-- The app inserts with "Prefer: return=minimal", so it never needs to read back its row.
grant insert on public.feedback to anon;
grant select, insert, delete on public.feedback to authenticated;
revoke select, update, delete on public.feedback from anon;
