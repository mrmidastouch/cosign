-- Approved phrase rules apply to new Circle messages before publication.
-- This migration installs the filter without adding any rules.
create function cosign_private.normalize_creator_circle_message_for_filter(p_text text)
returns text language sql immutable strict set search_path = ''
as $$
  select pg_catalog.btrim(pg_catalog.regexp_replace(
    pg_catalog.lower(pg_catalog.normalize(p_text, 'NFKC')), '[^[:alnum:]]+', ' ', 'g'));
$$;

create table cosign_private.creator_circle_message_filter_rules (
  phrase text primary key check (
    pg_catalog.char_length(phrase) between 3 and 120
    and phrase = cosign_private.normalize_creator_circle_message_for_filter(phrase)
  ),
  approval_reference text not null check (
    pg_catalog.char_length(pg_catalog.btrim(approval_reference)) between 1 and 160
  ),
  created_at timestamptz not null default pg_catalog.now()
);

alter table cosign_private.creator_circle_message_filter_rules enable row level security;
revoke all on table cosign_private.creator_circle_message_filter_rules
  from public, anon, authenticated;

create function cosign_private.filter_new_creator_circle_message()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_body text := ' ' || cosign_private.normalize_creator_circle_message_for_filter(new.body) || ' ';
begin
  if exists (
    select 1 from cosign_private.creator_circle_message_filter_rules rule
    where pg_catalog.strpos(v_body, ' ' || rule.phrase || ' ') > 0
  ) then
    raise exception 'creator_circle_message_filtered' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function cosign_private.normalize_creator_circle_message_for_filter(text)
  from public, anon, authenticated;
revoke all on function cosign_private.filter_new_creator_circle_message()
  from public, anon, authenticated;

create trigger creator_circle_filter_new_message
before insert on public.creator_circle_messages
for each row execute function cosign_private.filter_new_creator_circle_message();
