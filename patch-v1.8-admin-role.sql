-- ============================================================
-- VendorConnect patch v1.8: Admin role + delete-request workflow
-- Run in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- RUN THIS BEFORE deploying app v1.8 (app degrades gracefully,
-- but Admin features need this schema).
-- Rules enforced at database level:
--   * Admin: everything an Approved User can do, plus approve/reject
--     access requests and pending users, add/deactivate categories
--     and sourcing sources, edit any vendor.
--   * Admin can NEVER delete directly and can never create another
--     Admin/Super Admin or touch Admin/Super Admin accounts.
--   * Admin delete attempts become rows in delete_requests; only
--     Super Admin confirms (then the app performs the delete) or
--     rejects. All DELETE policies remain Super Admin only.
--   * Guest rule unchanged. Idempotent: safe to re-run.
-- ============================================================

-- ---------- 1. Allow 'admin' role ----------
do $$
begin
  alter table public.profiles drop constraint if exists profiles_role_check;
  alter table public.profiles add constraint profiles_role_check
    check (role in ('pending','approved','admin','super_admin','rejected'));
exception when duplicate_object then null;
end $$;

-- ---------- 2. Helper functions ----------
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles
                 where id = auth.uid() and role in ('admin','super_admin') and is_active);
$$;

-- Admin passes every approved-level policy (select/insert/update).
-- Delete policies use is_super_admin() and are NOT widened.
create or replace function public.is_approved()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles
                 where id = auth.uid()
                   and role in ('approved','admin','super_admin') and is_active);
$$;

-- Admin may edit any vendor (and its contacts/items/documents).
create or replace function public.can_edit_vendor(v_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (
    public.is_approved() and exists (
      select 1 from public.vendors where id = v_id and created_by = auth.uid()));
$$;

-- ---------- 3. Role-change guard ----------
-- Super Admin: anything. Admin: only approve/reject/activate/deactivate
-- pending/approved/rejected users; never grant admin/super_admin,
-- never modify an Admin or Super Admin account, never change own role.
create or replace function public.guard_profile_role()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (new.role is distinct from old.role
      or new.is_active is distinct from old.is_active)
     and auth.uid() is not null
     and not public.is_super_admin() then
    if public.is_admin()
       and old.id <> auth.uid()
       and old.role in ('pending','approved','rejected')
       and new.role in ('pending','approved','rejected') then
      return new;  -- Admin approving/rejecting a normal user
    end if;
    raise exception 'Only Super Admin can change roles or active status';
  end if;
  return new;
end; $$;

-- ---------- 4. Profiles: Admin can see users, manage normal users ----------
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select
  using (id = auth.uid() or public.is_admin());
drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles for update
  using (id = auth.uid() or public.is_super_admin()
         or (public.is_admin() and role in ('pending','approved','rejected')))
  with check (id = auth.uid() or public.is_super_admin()
         or (public.is_admin() and role in ('pending','approved','rejected')));

-- ---------- 5. Access requests: Admin approves/rejects ----------
drop policy if exists access_admin on public.access_requests;
drop policy if exists access_select on public.access_requests;
create policy access_select on public.access_requests for select
  using (public.is_admin());
drop policy if exists access_update on public.access_requests;
create policy access_update on public.access_requests for update
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists access_delete on public.access_requests;
create policy access_delete on public.access_requests for delete
  using (public.is_super_admin());
-- access_insert (anyone may submit) unchanged.

-- ---------- 6. Categories: Admin adds/deactivates, Super Admin deletes ----------
drop policy if exists categories_admin on public.categories;
drop policy if exists categories_insert on public.categories;
create policy categories_insert on public.categories for insert
  with check (public.is_admin());
drop policy if exists categories_update on public.categories;
create policy categories_update on public.categories for update
  using (public.is_admin())
  with check (public.is_super_admin() or deleted_at is null);
drop policy if exists categories_delete on public.categories;
create policy categories_delete on public.categories for delete
  using (public.is_super_admin());
-- categories_select (public read) unchanged.

-- ---------- 7. Sourcing sources: Admin adds/deactivates, Super Admin deletes ----------
drop policy if exists sources_admin on public.sourcing_sources;
drop policy if exists sources_insert on public.sourcing_sources;
create policy sources_insert on public.sourcing_sources for insert
  with check (public.is_admin());
drop policy if exists sources_update on public.sourcing_sources;
create policy sources_update on public.sourcing_sources for update
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists sources_delete on public.sourcing_sources;
create policy sources_delete on public.sourcing_sources for delete
  using (public.is_super_admin());
-- sources_select (approved read) unchanged.

-- ---------- 8. Delete requests ----------
create table if not exists public.delete_requests (
  id uuid primary key default gen_random_uuid(),
  entity_type text not null
    check (entity_type in ('vendor','contact','item','document',
                           'category','sourcing_source','review')),
  entity_id uuid not null,
  entity_label text not null,
  vendor_id uuid,               -- parent vendor, for context/navigation
  reason text,
  requested_by uuid not null references public.profiles(id),
  status text not null default 'pending'
    check (status in ('pending','approved','rejected')),
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists idx_delete_requests_status
  on public.delete_requests(status, created_at desc);
create index if not exists idx_delete_requests_requester
  on public.delete_requests(requested_by, created_at desc);

alter table public.delete_requests enable row level security;

-- Admin (or Super Admin) creates a request in own name only.
drop policy if exists delete_requests_insert on public.delete_requests;
create policy delete_requests_insert on public.delete_requests for insert
  with check (public.is_admin() and requested_by = auth.uid()
              and status = 'pending');
-- Super Admin sees all; Admin sees own requests (status tracking).
drop policy if exists delete_requests_select on public.delete_requests;
create policy delete_requests_select on public.delete_requests for select
  using (public.is_super_admin() or requested_by = auth.uid());
-- Only Super Admin confirms/rejects.
drop policy if exists delete_requests_update on public.delete_requests;
create policy delete_requests_update on public.delete_requests for update
  using (public.is_super_admin()) with check (public.is_super_admin());
drop policy if exists delete_requests_delete on public.delete_requests;
create policy delete_requests_delete on public.delete_requests for delete
  using (public.is_super_admin());

-- ---------- Verify ----------
select 'admin_role_allowed' as check_name,
       (select count(*) from public.profiles where role = 'admin') as rows
union all
select 'delete_requests_table', count(*) from public.delete_requests;
