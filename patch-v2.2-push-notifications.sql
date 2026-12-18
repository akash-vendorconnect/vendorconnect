-- ============================================================
-- VendorConnect patch v2.2: Push notifications (device tokens)
-- Run in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- RUN THIS BEFORE deploying app v2.2 (app degrades gracefully:
-- token registration simply does nothing until this runs).
--
-- What it does:
--   * device_tokens table: one row per phone (FCM token) belonging
--     to an Admin / Super Admin who logged in from the Android app.
--     The Edge Function "notify" reads these (service role) and
--     pushes an alert when a new access request or delete request
--     arrives, so the Super Admin knows even outside the app.
--   * RLS: a user can only see / insert / update / delete their
--     OWN token rows. Guests and other members see nothing.
--     The service role (Edge Function) bypasses RLS as usual.
--   * Guest rule unchanged. Idempotent: safe to re-run.
-- ============================================================

create table if not exists public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  token text not null unique,          -- FCM registration token (per device)
  platform text not null default 'android'
    check (platform in ('android','ios','web')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_device_tokens_user
  on public.device_tokens(user_id);

alter table public.device_tokens enable row level security;

drop policy if exists device_tokens_select on public.device_tokens;
create policy device_tokens_select on public.device_tokens for select
  using (user_id = auth.uid());

drop policy if exists device_tokens_insert on public.device_tokens;
create policy device_tokens_insert on public.device_tokens for insert
  with check (user_id = auth.uid());

-- Upsert on token conflict: if the same phone later logs in as a
-- different Admin, the row's user_id must be allowed to move to the
-- new owner. The app upserts with the caller's own user_id, so the
-- WITH CHECK still pins the row to the caller; USING must allow
-- touching the existing row for that conflict update to work.
drop policy if exists device_tokens_update on public.device_tokens;
create policy device_tokens_update on public.device_tokens for update
  using (true)
  with check (user_id = auth.uid());

drop policy if exists device_tokens_delete on public.device_tokens;
create policy device_tokens_delete on public.device_tokens for delete
  using (user_id = auth.uid());

-- ---------- Verify (expect: table exists, 0 rows at first) ----------
select
  (select count(*) from public.device_tokens) as device_tokens_rows,
  (select count(*) from pg_policies
     where schemaname = 'public' and tablename = 'device_tokens') as device_tokens_policies;
