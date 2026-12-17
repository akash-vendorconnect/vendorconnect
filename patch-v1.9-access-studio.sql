-- ============================================================
-- VendorConnect patch v1.9: Access Studio (role permission matrix)
-- Run in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- RUN THIS BEFORE deploying app v1.9 (app degrades gracefully to
-- built-in defaults if the table is missing, but Access Studio
-- toggles need this schema).
--
-- What it does:
--   * role_permissions table: what each role (approved / admin)
--     may do. Super Admin always has full access and is NOT
--     stored or toggleable. Pending / rejected / guest: none.
--   * Seeds defaults that reproduce v1.8 behaviour EXACTLY, so
--     nothing changes until the Super Admin flips a toggle in
--     Access Studio. Re-running never overwrites toggles
--     (on conflict do nothing).
--   * has_permission(perm) helper + key RLS policies wired to it:
--     vendor add, vendor edit (own/any), documents view/upload
--     (table + storage), review write, category manage, sourcing
--     manage, approve users, request delete.
--   * App-level only (no safe RLS equivalent): bulk_import,
--     marketplace_access, view_prices, backup_download. The app
--     hides those features; underlying reads stay approved-only.
--   * Guest rule unchanged. Delete policies remain Super Admin
--     only. Idempotent: safe to re-run.
-- ============================================================

-- ---------- 1. Permission matrix table ----------
create table if not exists public.role_permissions (
  role text not null check (role in ('approved','admin')),
  permission text not null,
  allowed boolean not null default false,
  updated_by uuid references public.profiles(id),
  updated_at timestamptz not null default now(),
  primary key (role, permission)
);

-- Defaults = v1.8 behaviour.
-- Approved User: add/edit own vendor, bulk import, Marketplace,
-- documents view+upload, reviews, view prices.
-- Admin: all of that + edit any vendor, categories, sourcing
-- sources, approve users, request delete. Backup: Super Admin
-- only (both false here; Super Admin bypasses the matrix).
insert into public.role_permissions (role, permission, allowed) values
  ('approved','vendor_add',        true),
  ('approved','vendor_edit_own',   true),
  ('approved','vendor_edit_any',   false),
  ('approved','bulk_import',       true),
  ('approved','marketplace_access',true),
  ('approved','documents_view',    true),
  ('approved','documents_upload',  true),
  ('approved','review_write',      true),
  ('approved','view_prices',       true),
  ('approved','category_manage',   false),
  ('approved','sourcing_manage',   false),
  ('approved','approve_users',     false),
  ('approved','request_delete',    false),
  ('approved','backup_download',   false),
  ('admin','vendor_add',           true),
  ('admin','vendor_edit_own',      true),
  ('admin','vendor_edit_any',      true),
  ('admin','bulk_import',          true),
  ('admin','marketplace_access',   true),
  ('admin','documents_view',       true),
  ('admin','documents_upload',     true),
  ('admin','review_write',         true),
  ('admin','view_prices',          true),
  ('admin','category_manage',      true),
  ('admin','sourcing_manage',      true),
  ('admin','approve_users',        true),
  ('admin','request_delete',       true),
  ('admin','backup_download',      false)
on conflict (role, permission) do nothing;

alter table public.role_permissions enable row level security;

-- Members may read the matrix (app loads own permissions);
-- only Super Admin changes it.
drop policy if exists role_permissions_select on public.role_permissions;
create policy role_permissions_select on public.role_permissions for select
  using (public.is_approved());
drop policy if exists role_permissions_insert on public.role_permissions;
create policy role_permissions_insert on public.role_permissions for insert
  with check (public.is_super_admin());
drop policy if exists role_permissions_update on public.role_permissions;
create policy role_permissions_update on public.role_permissions for update
  using (public.is_super_admin()) with check (public.is_super_admin());
drop policy if exists role_permissions_delete on public.role_permissions;
create policy role_permissions_delete on public.role_permissions for delete
  using (public.is_super_admin());

-- ---------- 2. has_permission helper ----------
-- Super Admin: always true. Approved/Admin: matrix lookup.
-- Pending/rejected/inactive/guest: false.
create or replace function public.has_permission(perm text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.is_active
      and (p.role = 'super_admin'
           or exists (select 1 from public.role_permissions rp
                      where rp.role = p.role
                        and rp.permission = perm
                        and rp.allowed)));
$$;

-- ---------- 3. Vendor add / edit ----------
drop policy if exists vendors_insert on public.vendors;
create policy vendors_insert on public.vendors for insert
  with check (public.is_approved()
              and public.has_permission('vendor_add')
              and created_by = auth.uid());

-- Edit any (Admin default) or edit own (Approved default).
-- Contacts/items/documents write policies already follow this.
create or replace function public.can_edit_vendor(v_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_permission('vendor_edit_any')
      or (public.has_permission('vendor_edit_own') and exists (
            select 1 from public.vendors
            where id = v_id and created_by = auth.uid()));
$$;

-- ---------- 4. Government documents view / upload ----------
drop policy if exists documents_select on public.vendor_documents;
create policy documents_select on public.vendor_documents for select
  using (public.is_approved() and public.has_permission('documents_view'));
drop policy if exists documents_write on public.vendor_documents;
create policy documents_write on public.vendor_documents for insert
  with check (public.is_approved()
              and public.has_permission('documents_upload')
              and public.can_edit_vendor(vendor_id));
drop policy if exists documents_update on public.vendor_documents;
create policy documents_update on public.vendor_documents for update
  using (public.has_permission('documents_upload')
         and public.can_edit_vendor(vendor_id))
  with check (public.has_permission('documents_upload')
              and public.can_edit_vendor(vendor_id));
-- documents_delete stays Super Admin only.

drop policy if exists docs_select on storage.objects;
create policy docs_select on storage.objects for select
  using (bucket_id = 'vendor-documents'
         and public.is_approved()
         and public.has_permission('documents_view'));
drop policy if exists docs_insert on storage.objects;
create policy docs_insert on storage.objects for insert
  with check (bucket_id = 'vendor-documents'
              and public.is_approved()
              and public.has_permission('documents_upload'));
drop policy if exists docs_update on storage.objects;
create policy docs_update on storage.objects for update
  using (bucket_id = 'vendor-documents'
         and public.is_approved()
         and public.has_permission('documents_upload'));
-- docs_delete stays Super Admin only.

-- ---------- 5. Reviews ----------
drop policy if exists reviews_insert on public.reviews;
create policy reviews_insert on public.reviews for insert
  with check (public.is_approved()
              and public.has_permission('review_write')
              and user_id = auth.uid());
drop policy if exists reviews_update on public.reviews;
create policy reviews_update on public.reviews for update
  using (public.is_super_admin()
         or (user_id = auth.uid() and public.has_permission('review_write')))
  with check (public.is_super_admin()
              or (user_id = auth.uid() and public.has_permission('review_write')));
-- reviews_delete stays Super Admin only.

-- ---------- 6. Categories / sourcing sources manage ----------
drop policy if exists categories_insert on public.categories;
create policy categories_insert on public.categories for insert
  with check (public.has_permission('category_manage'));
drop policy if exists categories_update on public.categories;
create policy categories_update on public.categories for update
  using (public.has_permission('category_manage'))
  with check (public.is_super_admin() or deleted_at is null);
-- categories_delete stays Super Admin only.

drop policy if exists sources_insert on public.sourcing_sources;
create policy sources_insert on public.sourcing_sources for insert
  with check (public.has_permission('sourcing_manage'));
drop policy if exists sources_update on public.sourcing_sources;
create policy sources_update on public.sourcing_sources for update
  using (public.has_permission('sourcing_manage'))
  with check (public.has_permission('sourcing_manage'));
-- sources_delete stays Super Admin only.

-- ---------- 7. Approve users (Admin default) ----------
-- Whoever holds approve_users may review access requests and
-- approve/reject/deactivate normal users — but the guard below
-- still blocks granting admin/super_admin or touching Admin /
-- Super Admin accounts. Only Super Admin makes Admins.
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select
  using (id = auth.uid() or public.has_permission('approve_users'));
drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles for update
  using (id = auth.uid() or public.is_super_admin()
         or (public.has_permission('approve_users')
             and role in ('pending','approved','rejected')))
  with check (id = auth.uid() or public.is_super_admin()
         or (public.has_permission('approve_users')
             and role in ('pending','approved','rejected')));

drop policy if exists access_select on public.access_requests;
create policy access_select on public.access_requests for select
  using (public.has_permission('approve_users'));
drop policy if exists access_update on public.access_requests;
create policy access_update on public.access_requests for update
  using (public.has_permission('approve_users'))
  with check (public.has_permission('approve_users'));
-- access_delete stays Super Admin only; access_insert unchanged.

create or replace function public.guard_profile_role()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (new.role is distinct from old.role
      or new.is_active is distinct from old.is_active)
     and auth.uid() is not null
     and not public.is_super_admin() then
    if public.has_permission('approve_users')
       and old.id <> auth.uid()
       and old.role in ('pending','approved','rejected')
       and new.role in ('pending','approved','rejected') then
      return new;  -- approving/rejecting a normal user
    end if;
    raise exception 'Only Super Admin can change roles or active status';
  end if;
  return new;
end; $$;

-- ---------- 8. Request delete (Admin default) ----------
drop policy if exists delete_requests_insert on public.delete_requests;
create policy delete_requests_insert on public.delete_requests for insert
  with check (public.has_permission('request_delete')
              and requested_by = auth.uid()
              and status = 'pending');
-- select (own / Super Admin all), update + delete (Super Admin
-- only) unchanged from v1.8.

-- ---------- Verify ----------
select 'role_permissions_rows' as check_name, count(*) as rows
  from public.role_permissions
union all
select 'approved_allowed', count(*) from public.role_permissions
  where role = 'approved' and allowed
union all
select 'admin_allowed', count(*) from public.role_permissions
  where role = 'admin' and allowed;
-- Expected on first run: 28 / 9 / 13.
