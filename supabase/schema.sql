-- GeoMap Mobile Supabase PostgreSQL Schema & Row-Level Security (RLS)
-- Jalankan pada Supabase SQL Editor sebelum mengaktifkan sinkronisasi cloud.

create extension if not exists "pgcrypto";

create table if not exists public.projects (
  id text primary key,
  name text not null,
  description text default '',
  mode text not null default 'personal' check (mode in ('personal', 'collaborative')),
  crs_code text not null default 'EPSG:4326',
  owner_id text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz null,
  deleted_by text null,
  delete_reason text null
);
alter table public.projects
  add column if not exists deleted_at timestamptz null;
alter table public.projects
  add column if not exists deleted_by text null;
alter table public.projects
  add column if not exists delete_reason text null;

-- Arsipkan tabel fitur lama tanpa menghapus datanya atau membuka akses API.
do $$
declare
  source_name text;
  archive_name text;
  policy_name text;
begin
  foreach source_name in array array['regions', 'tasks', 'form_definitions'] loop
    archive_name := 'archived_' || source_name;
    if to_regclass(format('public.%I', source_name)) is not null then
      if to_regclass(format('public.%I', archive_name)) is not null then
        raise exception
          'Migrasi dibatalkan: tabel public.% dan public.% sama-sama ada.',
          source_name, archive_name;
      end if;
      execute format(
        'alter table public.%I rename to %I',
        source_name,
        archive_name
      );
    end if;
    if to_regclass(format('public.%I', archive_name)) is not null then
      for policy_name in
        select policyname
        from pg_policies
        where schemaname = 'public'
          and tablename = archive_name
      loop
        execute format(
          'drop policy %I on public.%I',
          policy_name,
          archive_name
        );
      end loop;
      execute format(
        'alter table public.%I enable row level security',
        archive_name
      );
      execute format(
        'revoke all on table public.%I from anon, authenticated',
        archive_name
      );
    end if;
  end loop;
end
$$;

create table if not exists public.project_members (
  id text primary key,
  project_id text not null references public.projects(id) on delete cascade,
  user_id text not null,
  username text not null,
  full_name text not null,
  synthetic_email text not null,
  role text not null default 'member' check (role in ('admin', 'member')),
  work_area text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (project_id, username)
);
alter table public.project_members
  add column if not exists work_area text not null default '';

create table if not exists public.folders (
  id text primary key,
  project_id text not null references public.projects(id) on delete cascade,
  parent_id text null,
  name text not null,
  created_by text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz null,
  deleted_by text null,
  delete_reason text null
);

create table if not exists public.layers (
  id text primary key,
  project_id text not null references public.projects(id) on delete cascade,
  folder_id text null,
  name text not null,
  geometry_type text not null,
  color_hex text not null default '#2E7D32',
  opacity double precision not null default 0.85,
  is_visible boolean not null default true,
  sort_order integer not null default 0,
  created_by text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz null,
  deleted_by text null,
  delete_reason text null
);

create table if not exists public.features (
  id text primary key,
  project_id text not null references public.projects(id) on delete cascade,
  layer_id text not null,
  folder_id text null,
  name text not null,
  geometry_type text not null,
  geometry_json jsonb not null,
  attributes_json jsonb not null default '{}'::jsonb,
  version integer not null default 1,
  created_by text not null,
  updated_by text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz null,
  deleted_by text null,
  delete_reason text null
);

create index if not exists idx_features_project on public.features (project_id);
create index if not exists idx_features_layer on public.features (layer_id);

create table if not exists public.feature_versions (
  id text primary key,
  project_id text not null references public.projects(id) on delete cascade,
  feature_id text not null references public.features(id) on delete cascade,
  version integer not null,
  name text not null,
  geometry_type text not null,
  geometry_json jsonb not null,
  attributes_json jsonb not null default '{}'::jsonb,
  changed_by text not null,
  change_summary text null,
  created_at timestamptz not null default now()
);

create table if not exists public.photos (
  id text primary key,
  project_id text not null references public.projects(id) on delete cascade,
  feature_id text null,
  storage_path text null,
  latitude double precision null,
  longitude double precision null,
  accuracy_meters double precision null,
  caption text default '',
  created_by text not null,
  created_at timestamptz not null default now()
);

-- Aktifkan Row-Level Security
alter table public.projects enable row level security;
alter table public.project_members enable row level security;
alter table public.folders enable row level security;
alter table public.layers enable row level security;
alter table public.features enable row level security;
alter table public.feature_versions enable row level security;
alter table public.photos enable row level security;

create or replace function public.is_project_member(p_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.projects p
    where p.id = p_id and p.owner_id = auth.uid()::text
  ) or exists (
    select 1 from public.project_members m
    where m.project_id = p_id
      and m.user_id = auth.uid()::text
      and m.is_active = true
  );
$$;

create or replace function public.is_project_admin(p_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.projects p
    where p.id = p_id and p.owner_id = auth.uid()::text
  ) or exists (
    select 1 from public.project_members m
    where m.project_id = p_id
      and m.user_id = auth.uid()::text
      and m.role = 'admin'
      and m.is_active = true
  );
$$;

revoke all on function public.is_project_member(text) from public;
revoke all on function public.is_project_admin(text) from public;
grant execute on function public.is_project_member(text) to authenticated, service_role;
grant execute on function public.is_project_admin(text) to authenticated, service_role;

drop policy if exists "member_select_projects" on public.projects;
drop policy if exists "owner_manage_projects" on public.projects;
drop policy if exists "member_rw_features" on public.features;
drop policy if exists "member_rw_layers" on public.layers;
drop policy if exists "member_rw_folders" on public.folders;
drop policy if exists "member_rw_versions" on public.feature_versions;
drop policy if exists "member_rw_photos" on public.photos;

drop policy if exists "project_select_members" on public.projects;
drop policy if exists "project_insert_owner" on public.projects;
drop policy if exists "project_update_admin" on public.projects;
drop policy if exists "project_delete_admin" on public.projects;
create policy "project_select_members" on public.projects
  for select to authenticated
  using (public.is_project_member(id));
create policy "project_insert_owner" on public.projects
  for insert to authenticated
  with check (owner_id = auth.uid()::text);
create policy "project_update_admin" on public.projects
  for update to authenticated
  using (public.is_project_admin(id))
  with check (public.is_project_admin(id));
create policy "project_delete_admin" on public.projects
  for delete to authenticated
  using (public.is_project_admin(id));

drop policy if exists "project_members_select" on public.project_members;
drop policy if exists "project_members_insert_admin" on public.project_members;
drop policy if exists "project_members_update_admin" on public.project_members;
drop policy if exists "project_members_delete_admin" on public.project_members;
create policy "project_members_select" on public.project_members
  for select to authenticated
  using (
    user_id = auth.uid()::text
    or public.is_project_admin(project_id)
  );
create policy "project_members_insert_admin" on public.project_members
  for insert to authenticated
  with check (public.is_project_admin(project_id));
create policy "project_members_update_admin" on public.project_members
  for update to authenticated
  using (public.is_project_admin(project_id))
  with check (public.is_project_admin(project_id));
create policy "project_members_delete_admin" on public.project_members
  for delete to authenticated
  using (public.is_project_admin(project_id));

drop policy if exists "features_select_members" on public.features;
drop policy if exists "features_insert_owner" on public.features;
drop policy if exists "features_update_owner" on public.features;
drop policy if exists "features_delete_admin" on public.features;
create policy "features_select_members" on public.features
  for select to authenticated
  using (public.is_project_member(project_id));
create policy "features_insert_owner" on public.features
  for insert to authenticated
  with check (
    public.is_project_admin(project_id)
    or (
      public.is_project_member(project_id)
      and created_by = auth.uid()::text
      and updated_by = auth.uid()::text
    )
  );
create policy "features_update_owner" on public.features
  for update to authenticated
  using (
    public.is_project_admin(project_id)
    or (
      public.is_project_member(project_id)
      and created_by = auth.uid()::text
    )
  )
  with check (
    public.is_project_admin(project_id)
    or (
      public.is_project_member(project_id)
      and created_by = auth.uid()::text
      and updated_by = auth.uid()::text
    )
  );
create policy "features_delete_admin" on public.features
  for delete to authenticated
  using (public.is_project_admin(project_id));

drop policy if exists "folders_select_members" on public.folders;
drop policy if exists "folders_insert_owner" on public.folders;
drop policy if exists "folders_update_owner" on public.folders;
drop policy if exists "folders_delete_admin" on public.folders;
create policy "folders_select_members" on public.folders
  for select to authenticated
  using (public.is_project_member(project_id));
create policy "folders_insert_owner" on public.folders
  for insert to authenticated
  with check (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  );
create policy "folders_update_owner" on public.folders
  for update to authenticated
  using (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  )
  with check (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  );
create policy "folders_delete_admin" on public.folders
  for delete to authenticated
  using (public.is_project_admin(project_id));

drop policy if exists "layers_select_members" on public.layers;
drop policy if exists "layers_insert_owner" on public.layers;
drop policy if exists "layers_update_owner" on public.layers;
drop policy if exists "layers_delete_admin" on public.layers;
create policy "layers_select_members" on public.layers
  for select to authenticated
  using (public.is_project_member(project_id));
create policy "layers_insert_owner" on public.layers
  for insert to authenticated
  with check (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  );
create policy "layers_update_owner" on public.layers
  for update to authenticated
  using (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  )
  with check (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  );
create policy "layers_delete_admin" on public.layers
  for delete to authenticated
  using (public.is_project_admin(project_id));

drop policy if exists "versions_select_members" on public.feature_versions;
drop policy if exists "versions_insert_owner" on public.feature_versions;
drop policy if exists "versions_update_admin" on public.feature_versions;
drop policy if exists "versions_delete_admin" on public.feature_versions;
create policy "versions_select_members" on public.feature_versions
  for select to authenticated
  using (public.is_project_member(project_id));
create policy "versions_insert_owner" on public.feature_versions
  for insert to authenticated
  with check (
    public.is_project_admin(project_id)
    or (
      public.is_project_member(project_id)
      and changed_by = auth.uid()::text
    )
  );
create policy "versions_update_admin" on public.feature_versions
  for update to authenticated
  using (public.is_project_admin(project_id))
  with check (public.is_project_admin(project_id));
create policy "versions_delete_admin" on public.feature_versions
  for delete to authenticated
  using (public.is_project_admin(project_id));

drop policy if exists "photos_select_members" on public.photos;
drop policy if exists "photos_insert_owner" on public.photos;
drop policy if exists "photos_update_owner" on public.photos;
drop policy if exists "photos_delete_admin" on public.photos;
create policy "photos_select_members" on public.photos
  for select to authenticated
  using (public.is_project_member(project_id));
create policy "photos_insert_owner" on public.photos
  for insert to authenticated
  with check (
    public.is_project_admin(project_id)
    or (
      public.is_project_member(project_id)
      and created_by = auth.uid()::text
    )
  );
create policy "photos_update_owner" on public.photos
  for update to authenticated
  using (
    public.is_project_admin(project_id)
    or (public.is_project_member(project_id) and created_by = auth.uid()::text)
  )
  with check (
    public.is_project_admin(project_id)
    or (
      public.is_project_member(project_id)
      and created_by = auth.uid()::text
    )
  );
create policy "photos_delete_admin" on public.photos
  for delete to authenticated
  using (public.is_project_admin(project_id));

-- Bucket Storage untuk foto survei
insert into storage.buckets (id, name, public)
values ('survey-photos', 'survey-photos', false)
on conflict (id) do nothing;

drop policy if exists "survey_photos_select_project_members" on storage.objects;
drop policy if exists "survey_photos_insert_project_members" on storage.objects;
drop policy if exists "survey_photos_update_owner" on storage.objects;
drop policy if exists "survey_photos_delete_project_admin" on storage.objects;
create policy "survey_photos_select_project_members" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'survey-photos'
    and public.is_project_member((storage.foldername(name))[1])
  );
create policy "survey_photos_insert_project_members" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'survey-photos'
    and public.is_project_member((storage.foldername(name))[1])
  );
create policy "survey_photos_update_owner" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'survey-photos'
    and public.is_project_member((storage.foldername(name))[1])
    and (
      owner_id = auth.uid()::text
      or public.is_project_admin((storage.foldername(name))[1])
    )
  )
  with check (
    bucket_id = 'survey-photos'
    and public.is_project_member((storage.foldername(name))[1])
    and (
      owner_id = auth.uid()::text
      or public.is_project_admin((storage.foldername(name))[1])
    )
  );
create policy "survey_photos_delete_project_admin" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'survey-photos'
    and public.is_project_admin((storage.foldername(name))[1])
  );
