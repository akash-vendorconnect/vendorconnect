-- VendorConnect patch v1.3: government documents + marketplace sourcing
create table if not exists public.vendor_documents (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.vendors(id) on delete cascade,
  doc_type text not null check (doc_type in ('trade_license','tin','bin_vat','nid','bank','other')),
  doc_number text,
  file_path text,
  file_name text,
  expiry_date date,
  uploaded_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.vendor_documents enable row level security;
drop policy if exists documents_select on public.vendor_documents;
create policy documents_select on public.vendor_documents for select using (public.is_approved());
drop policy if exists documents_write on public.vendor_documents;
create policy documents_write on public.vendor_documents for insert
  with check (public.is_approved() and public.can_edit_vendor(vendor_id));
drop policy if exists documents_update on public.vendor_documents;
create policy documents_update on public.vendor_documents for update
  using (public.can_edit_vendor(vendor_id)) with check (public.can_edit_vendor(vendor_id));
drop policy if exists documents_delete on public.vendor_documents;
create policy documents_delete on public.vendor_documents for delete using (public.is_super_admin());

insert into storage.buckets (id, name, public) values ('vendor-documents','vendor-documents', false)
on conflict (id) do nothing;
drop policy if exists docs_select on storage.objects;
create policy docs_select on storage.objects for select
  using (bucket_id = 'vendor-documents' and public.is_approved());
drop policy if exists docs_insert on storage.objects;
create policy docs_insert on storage.objects for insert
  with check (bucket_id = 'vendor-documents' and public.is_approved());
drop policy if exists docs_update on storage.objects;
create policy docs_update on storage.objects for update
  using (bucket_id = 'vendor-documents' and public.is_approved());
drop policy if exists docs_delete on storage.objects;
create policy docs_delete on storage.objects for delete
  using (bucket_id = 'vendor-documents' and public.is_super_admin());

alter table public.vendor_items add column if not exists unit_price numeric;
alter table public.vendor_items add column if not exists currency text not null default 'BDT';
alter table public.vendor_items add column if not exists moq text;
alter table public.vendor_items add column if not exists lead_time text;

create table if not exists public.sourcing_sources (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  scope text not null check (scope in ('local','international','online')),
  country text,
  location text,
  website text,
  specialties text,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.sourcing_sources enable row level security;
drop policy if exists sources_select on public.sourcing_sources;
create policy sources_select on public.sourcing_sources for select using (public.is_approved());
drop policy if exists sources_admin on public.sourcing_sources;
create policy sources_admin on public.sourcing_sources for all
  using (public.is_super_admin()) with check (public.is_super_admin());

insert into public.sourcing_sources (name, scope, country, location, website, specialties, notes)
select * from (values
  ('Alibaba','international','China',null,'https://www.alibaba.com','Bulk manufacturing, packaging, machinery, electronics','MOQ and supplier verification important; compare landed cost'),
  ('Made-in-China','international','China',null,'https://www.made-in-china.com','Industrial goods, machinery, materials','Verify supplier audits before advance payment'),
  ('Global Sources','international','Hong Kong / China',null,'https://www.globalsources.com','Electronics, consumer goods, components','Verified suppliers focus'),
  ('AliExpress','online','China',null,'https://www.aliexpress.com','Small quantity, samples, electronics','Good for samples before bulk order'),
  ('IndiaMART','international','India',null,'https://www.indiamart.com','Machinery, chemicals, packaging, industrial supplies','Near market; check export terms to Bangladesh'),
  ('Daraz Bangladesh','online','Bangladesh',null,'https://www.daraz.com.bd','Retail and small wholesale, electronics, stationery','Fast local delivery; compare seller rating'),
  ('Islampur','local','Bangladesh','Old Dhaka','', 'Textiles, fabrics, garments accessories','Wholesale market'),
  ('Nawabpur','local','Bangladesh','Old Dhaka','', 'Hardware, tools, electrical, industrial supplies','Wholesale market'),
  ('Dholaikhal','local','Bangladesh','Dhaka','', 'Machinery, vehicle parts, engineering','Workshop and machinery hub'),
  ('Karwan Bazar','local','Bangladesh','Dhaka','', 'Food, grocery, packaging, daily goods','Major wholesale hub'),
  ('Chawkbazar','local','Bangladesh','Old Dhaka','', 'Chemicals, cosmetics raw materials, food items','Wholesale market'),
  ('Station Road / Motijheel','local','Bangladesh','Dhaka','', 'Stationery, printing, office supplies','Wholesale and retail')
) as v(name, scope, country, location, website, specialties, notes)
where not exists (select 1 from public.sourcing_sources s where s.name = v.name);

select 'documents_table' as check_name, count(*) as rows from public.vendor_documents
union all select 'sourcing_sources', count(*) from public.sourcing_sources;
