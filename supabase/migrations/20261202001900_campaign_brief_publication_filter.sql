-- Apply approved brief rules at the publication pointer, after validation and
-- before a new version can be read by Creators. Drafts and prior receipts are unaffected.
create table cosign_private.campaign_brief_publication_filter_rules (
  phrase text primary key check (
    pg_catalog.char_length(phrase) between 3 and 120
    and phrase = cosign_private.normalize_creator_circle_message_for_filter(phrase)
  ),
  approval_reference text not null check (
    pg_catalog.char_length(pg_catalog.btrim(approval_reference)) between 1 and 160
  ),
  created_at timestamptz not null default pg_catalog.now()
);

alter table cosign_private.campaign_brief_publication_filter_rules enable row level security;
revoke all on table cosign_private.campaign_brief_publication_filter_rules
  from public, anon, authenticated;

create function cosign_private.filter_new_published_campaign_brief()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if exists (
    select 1
    from public.campaign_versions brief
    left join public.campaign_shop_details shop
      on shop.campaign_id = brief.campaign_id and shop.version = brief.version
    left join public.campaign_ugc_details ugc
      on ugc.campaign_id = brief.campaign_id and ugc.version = brief.version
    left join public.campaign_meta_ads_details meta
      on meta.campaign_id = brief.campaign_id and meta.version = brief.version
    cross join lateral (
      select pg_catalog.unnest(array[
        brief.title, brief.brief, brief.requirements, brief.deliverables_summary,
        brief.rights_summary, brief.account_requirements, brief.commission_terms,
        brief.product_terms, brief.reimbursement_terms, shop.product_name,
        ugc.posting_model, ugc.usage_terms, meta.creative_scope, meta.usage_terms
      ]) as content
      union all
      select field.content
      from pg_catalog.jsonb_array_elements(brief.deliverable_items) item
      cross join lateral (values (item ->> 'title'), (item ->> 'instructions')) field(content)
      union all
      select example.note from public.campaign_examples example
      where example.campaign_id = brief.campaign_id and example.version = brief.version
    ) field
    join cosign_private.campaign_brief_publication_filter_rules rule
      on pg_catalog.strpos(
        ' ' || cosign_private.normalize_creator_circle_message_for_filter(field.content) || ' ',
        ' ' || rule.phrase || ' '
      ) > 0
    where brief.campaign_id = new.id and brief.version = new.published_version
  ) then
    raise exception 'campaign_publish_content_filtered' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function cosign_private.filter_new_published_campaign_brief()
  from public, anon, authenticated;

-- PostgreSQL runs same-kind triggers by name. The existing required-field
-- guards run before this check. Publication retries return before the update.
create trigger campaigns_screen_new_published_brief
before update of published_version on public.campaigns
for each row
when (new.published_version is not null and old.published_version is distinct from new.published_version)
execute function cosign_private.filter_new_published_campaign_brief();
