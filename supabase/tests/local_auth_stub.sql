-- Local PostgreSQL-only stand-in for the Supabase Auth objects used by migrations.
-- Never apply this file to a Supabase project.
do $$
begin
  if not exists (select from pg_catalog.pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select from pg_catalog.pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
end;
$$;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid
language sql stable
as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;

-- Hosted Supabase grants function EXECUTE to anon explicitly by default.
-- Reproduce that behavior so a PUBLIC-only revoke cannot pass these tests.
alter default privileges in schema public grant execute on functions to anon, authenticated;
