-- Deal and Campaign Room rules are approved independently. No rules ship with this migration.
create table cosign_private.campaign_message_filter_rules (
  surface text not null check (surface in ('deal_conversation', 'campaign_room')),
  phrase text not null check (
    pg_catalog.char_length(phrase) between 3 and 120
    and phrase = cosign_private.normalize_creator_circle_message_for_filter(phrase)
  ),
  approval_reference text not null check (
    pg_catalog.char_length(pg_catalog.btrim(approval_reference)) between 1 and 160
  ),
  created_at timestamptz not null default pg_catalog.now(),
  primary key (surface, phrase)
);

alter table cosign_private.campaign_message_filter_rules enable row level security;
revoke all on table cosign_private.campaign_message_filter_rules from public, anon, authenticated;

create function cosign_private.filter_new_campaign_message()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_body text := ' ' || cosign_private.normalize_creator_circle_message_for_filter(new.body) || ' ';
begin
  if exists (
    select 1 from cosign_private.campaign_message_filter_rules rule
    where rule.surface = tg_argv[0]
      and pg_catalog.strpos(v_body, ' ' || rule.phrase || ' ') > 0
  ) then
    raise exception 'campaign_message_filtered' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function cosign_private.filter_new_campaign_message() from public, anon, authenticated;

-- PostgreSQL runs same-kind triggers by name. The Brand scope guards run first.
create trigger deal_private_message_content_filter
before insert on public.deal_private_messages
for each row execute function cosign_private.filter_new_campaign_message('deal_conversation');

create trigger campaign_room_message_content_filter
before insert on public.campaign_room_messages
for each row execute function cosign_private.filter_new_campaign_message('campaign_room');
