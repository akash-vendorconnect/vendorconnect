-- ============================================================
-- VendorConnect patch v2.0: Smart Sourcing
-- Run in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- RUN THIS BEFORE deploying app v2.0 (app degrades gracefully:
-- search-gap logging simply does nothing until this runs).
--
-- What it does:
--   * search_gaps table: product/service searches by approved
--     members that found NO supplier, so Admins can see which
--     vendors still need to be entered. One row per normalized
--     term; repeat searches increase the counter.
--   * log_search_gap(term) RPC: approved members call it; it
--     inserts or increments atomically. Guest/pending cannot.
--   * Admin + Super Admin read the list and mark gaps resolved.
--     Nobody deletes gap rows from the app (Super Admin only
--     at database level, as everywhere else).
--   * vendor_items.updated_at already exists with a touch
--     trigger (price freshness); ensured here for safety.
--   * Guest rule unchanged. Idempotent: safe to re-run.
-- ============================================================

-- ---------- 1. Search gaps table ----------
create table if not exists public.search_gaps (
  id uuid primary key default gen_random_uuid(),
  term text not null,                    -- as typed (latest form)
  term_norm text not null unique,        -- normalized, dedupe key
  search_count integer not null default 1,
  status text not null default 'open'
    check (status in ('open','resolved')),
  first_searched_by uuid references public.profiles(id),
  last_searched_by uuid references public.profiles(id),
  first_searched_at timestamptz not null default now(),
  last_searched_at timestamptz not null default now(),
  resolved_by uuid references public.profiles(id),
  resolved_at timestamptz
);
create index if not exists idx_search_gaps_status
  on public.search_gaps(status, search_count desc, last_searched_at desc);

alter table public.search_gaps enable row level security;

-- Admin + Super Admin see the list. (Members who logged a gap
-- do not need to read it back.)
drop policy if exists search_gaps_select on public.search_gaps;
create policy search_gaps_select on public.search_gaps for select
  using (public.is_admin());
-- Direct inserts are not used by the app (RPC below), but allow
-- approved members to insert in their own name as a fallback.
drop policy if exists search_gaps_insert on public.search_gaps;
create policy search_gaps_insert on public.search_gaps for insert
  with check (public.is_approved() and last_searched_by = auth.uid());
-- Only Admin + Super Admin mark resolved / reopen.
drop policy if exists search_gaps_update on public.search_gaps;
create policy search_gaps_update on public.search_gaps for update
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists search_gaps_delete on public.search_gaps;
create policy search_gaps_delete on public.search_gaps for delete
  using (public.is_super_admin());

-- ---------- 2. Atomic log RPC ----------
-- Normalizes the term the same way the app does (lowercase,
-- punctuation to spaces, collapse whitespace), then inserts or
-- increments. A resolved gap that is searched again reopens.
create or replace function public.log_search_gap(p_term text)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_term text := btrim(coalesce(p_term, ''));
  v_norm text;
begin
  if not public.is_approved() then
    raise exception 'Only approved members can log search gaps';
  end if;
  -- The app sends an already-normalized term (Bangla-safe);
  -- here we only lowercase and collapse whitespace.
  v_norm := btrim(regexp_replace(lower(v_term), '\s+', ' ', 'g'));
  if v_norm = '' or length(v_norm) < 2 then
    return;
  end if;
  insert into public.search_gaps
    (term, term_norm, first_searched_by, last_searched_by)
  values (left(v_term, 120), left(v_norm, 120), auth.uid(), auth.uid())
  on conflict (term_norm) do update set
    term = excluded.term,
    search_count = public.search_gaps.search_count + 1,
    last_searched_by = auth.uid(),
    last_searched_at = now(),
    status = 'open',
    resolved_by = null,
    resolved_at = null;
end; $$;
revoke all on function public.log_search_gap(text) from public;
grant execute on function public.log_search_gap(text) to authenticated;

-- ---------- 3. Price freshness (already in schema; ensure) ----------
alter table public.vendor_items
  add column if not exists updated_at timestamptz not null default now();
create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end; $$;
drop trigger if exists trg_items_touch on public.vendor_items;
create trigger trg_items_touch before update on public.vendor_items
  for each row execute function public.touch_updated_at();

-- ---------- Verify ----------
select 'search_gaps_table' as check_name, count(*) as rows
  from public.search_gaps
union all
select 'search_gaps_open', count(*) from public.search_gaps
  where status = 'open'
union all
select 'vendor_items_updated_at', count(*) from information_schema.columns
  where table_schema = 'public' and table_name = 'vendor_items'
    and column_name = 'updated_at';
-- Expected on first run: 0 / 0 / 1.
