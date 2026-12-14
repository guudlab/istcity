-- TEST FIXTURE ONLY. Recreates the few pieces of a Supabase database that our
-- migrations rely on, so they can run on a plain postgis/postgis container in
-- CI. A real Supabase project already has all of these; never apply this there.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;
create schema if not exists extensions;
create schema if not exists auth;
create table if not exists auth.users (id uuid primary key, is_anonymous boolean not null default false);
-- Supabase grants anon/authenticated broad default access to `public`; mimic that
-- so the lock-down test proves our schemas are closed even next to an open one.
grant usage on schema public to anon, authenticated;
