-- iCityLive Phase 3 schema (architecture §14.3).
-- map.*  : data derived from OpenStreetMap (ODbL), replaced per snapshot.
-- game.* : our own game data, keyed by property_id.
-- Players and the publishable key never reach these tables directly: RLS is on
-- with no policies, and anon/authenticated have no grants. Only the API role reads them.

create extension if not exists postgis with schema extensions;

create schema if not exists map;
create schema if not exists game;

-- ---------------------------------------------------------------- map data
create table map.snapshots (
  snapshot_id      bigint generated always as identity primary key,
  region           text        not null,
  osm_timestamp    timestamptz not null,
  pipeline_version text        not null,
  content_hash     text        not null,
  imported_at      timestamptz not null default now(),
  is_current       boolean     not null default false,
  stats            jsonb       not null default '{}'::jsonb,
  unique (region, content_hash)
);
-- At most one current snapshot per region.
create unique index snapshots_one_current on map.snapshots (region) where is_current;

create table map.mahalleler (
  snapshot_id  bigint not null references map.snapshots on delete cascade,
  mahalle_key  text   not null,          -- normalised name (pipeline normName), stable across snapshots
  name         text   not null,
  osm_id       text,
  geom         extensions.geometry(MultiPolygon, 4326) not null,
  primary key (snapshot_id, mahalle_key)
);
create index mahalleler_geom on map.mahalleler using gist (geom);

create table map.buildings (
  snapshot_id     bigint  not null references map.snapshots on delete cascade,
  building_id     text    not null check (building_id ~ '^[wr][0-9]+(_[0-9]+)?$'),   -- as in the chunks
  geom            extensions.geometry(MultiPolygon, 4326) not null,
  centroid        extensions.geometry(Point, 4326) not null,
  area_m2         real    not null check (area_m2 >= 0),
  category        text    not null,
  use             text    not null check (use in ('residential', 'retail', 'office', 'landmark', 'other')),
  frontage_m      real,
  landmark_dist_m real,
  height_m        real    not null,
  eligible        boolean not null,
  mahalle_key     text,
  chunk_i         integer not null,
  chunk_j         integer not null,
  name            text,
  address         text,
  primary key (snapshot_id, building_id)
);
create index buildings_geom  on map.buildings using gist (geom);
create index buildings_chunk on map.buildings (snapshot_id, chunk_i, chunk_j);
create index buildings_mahalle on map.buildings (snapshot_id, mahalle_key);

-- --------------------------------------------------------------- game data
create table game.properties (
  property_id      uuid primary key default gen_random_uuid(),
  region           text   not null,
  geom             extensions.geometry(MultiPolygon, 4326) not null,  -- footprint when created
  created_snapshot bigint not null references map.snapshots,
  retired_snapshot bigint references map.snapshots,
  retired_reason   text check (retired_reason in ('demolished', 'split', 'merged')),
  created_at       timestamptz not null default now(),
  check ((retired_snapshot is null) = (retired_reason is null))
);
create index properties_geom on game.properties using gist (geom);
create index properties_live on game.properties (region) where retired_snapshot is null;

create table game.property_buildings (
  property_id uuid   not null references game.properties on delete cascade,
  snapshot_id bigint not null references map.snapshots on delete cascade,
  building_id text   not null,
  match       text   not null check (match in ('same_id', 'geometry', 'new')),
  iou         real   check (iou between 0 and 1),
  primary key (property_id, snapshot_id),
  unique (snapshot_id, building_id),
  foreign key (snapshot_id, building_id) references map.buildings (snapshot_id, building_id) on delete cascade
);

create table game.zones (
  zone_id      text primary key check (zone_id ~ '^[a-z0-9_]+$'),
  region       text    not null,
  name         text    not null,
  mahalle_keys text[]  not null,
  state        text    not null default 'closed' check (state in ('closed', 'open')),
  opened_at    timestamptz,
  target_share real    not null default 0.35 check (target_share >= 0 and target_share < 0.5),
  check ((state = 'open') = (opened_at is not null))
);

create table game.curation_runs (
  run_id      bigint generated always as identity primary key,
  snapshot_id bigint not null references map.snapshots,
  rules_hash  text   not null,
  ran_at      timestamptz not null default now(),
  report      jsonb  not null default '{}'::jsonb
);

create table game.property_curation (
  property_id uuid   primary key references game.properties on delete cascade,
  run_id      bigint not null references game.curation_runs,
  zone_id     text   references game.zones,
  listing     text   not null check (listing in ('for_sale', 'not_for_sale', 'landmark', 'zone_closed')),
  score       real,
  reason      text   not null
);
create index property_curation_listing on game.property_curation (listing);

create table game.curation_overrides (
  building_id text primary key check (building_id ~ '^[wr][0-9]+(_[0-9]+)?$'),
  force       text not null check (force in ('for_sale', 'not_for_sale', 'landmark')),
  note        text not null default ''
);

create table game.players (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  created_at   timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  display_name text
);

-- ------------------------------------------------------------ lock-down
do $$
declare t record;
begin
  for t in select schemaname, tablename from pg_tables where schemaname in ('map', 'game') loop
    execute format('alter table %I.%I enable row level security', t.schemaname, t.tablename);
  end loop;
end $$;

revoke all on schema map, game from public, anon, authenticated;
revoke all on all tables    in schema map, game from public, anon, authenticated;
revoke all on all sequences in schema map, game from public, anon, authenticated;
alter default privileges in schema map, game revoke all on tables    from public, anon, authenticated;
alter default privileges in schema map, game revoke all on sequences from public, anon, authenticated;
alter default privileges in schema map, game revoke all on functions from public, anon, authenticated;

-- ------------------------------------------------------------- API role
-- The API connects with the project's database URL and runs every request
-- inside `set local role icitylive_api`: read-only on map and game, plus its
-- own bookkeeping row in game.players. No other writes (Phase 3 is read-only).
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'icitylive_api') then
    create role icitylive_api nologin;
  end if;
end $$;
grant icitylive_api to current_user;

grant usage on schema map, game, extensions to icitylive_api;
grant select on all tables in schema map, game to icitylive_api;
grant insert, update (last_seen_at) on game.players to icitylive_api;

-- RLS is on and the API role does not own the tables, so it needs explicit policies: read everything, write only players.
do $$
declare t record;
begin
  for t in select schemaname, tablename from pg_tables where schemaname in ('map', 'game') loop
    execute format('create policy api_read on %I.%I for select to icitylive_api using (true)', t.schemaname, t.tablename);
  end loop;
end $$;
create policy api_insert_players on game.players for insert to icitylive_api with check (true);
create policy api_update_players on game.players for update to icitylive_api using (true) with check (true);
