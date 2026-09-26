-- Run after support_tickets.sql; public_campaign_cards.sql used this same
-- published Shop fixture and deliberately left its listing/Brand private.
select set_config('cosign.test.public_brand_campaign', (
  select c.id::text
  from public.campaigns c
  join public.campaign_versions v
    on v.campaign_id = c.id and v.version = 2
  where v.title = 'Product partnership'
  limit 1
), false);

update public.profiles set published_at = coalesce(published_at, now())
where handle = 'shop_media_brand';
update public.campaigns set visibility = 'public', state = 'published',
  published_version = 2, published_at = coalesce(published_at, now()),
  application_intake = 'paused'
where id = current_setting('cosign.test.public_brand_campaign')::uuid;

-- Add an older public UGC listing for this same Brand so the SQL cursor test
-- exercises an actual second page item rather than only excluding one row.
insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  latest_version, published_version, published_at,
  created_by_user_id, create_request_id
)
select 'ac000000-0000-0000-0000-000000000001', c.brand_workspace_id,
  'ugc', 'public', 'draft', 'paused', 1, null,
  null, c.created_by_user_id,
  'ad000000-0000-0000-0000-000000000001'
from public.campaigns c
where c.id = current_setting('cosign.test.public_brand_campaign')::uuid;
insert into public.campaign_versions (campaign_id, version, kind, title)
values ('ac000000-0000-0000-0000-000000000001', 1, 'ugc', 'Older public UGC');
update public.campaigns set state = 'published', published_version = 1,
  published_at = (
    select c.published_at - interval '1 day' from public.campaigns c
    where c.id = current_setting('cosign.test.public_brand_campaign')::uuid
  )
where id = 'ac000000-0000-0000-0000-000000000001';

do $$
begin
  if not exists (
    select 1 from public.campaigns c
    where c.id = current_setting('cosign.test.public_brand_campaign')::uuid
      and c.latest_version > c.published_version
  ) then
    raise exception 'Brand card fixture must include a newer unpublished draft';
  end if;
end;
$$;

do $$
begin
  if not has_function_privilege('anon',
      'public.list_public_brand_campaign_cards(text,timestamptz,uuid,integer)',
      'execute') then
    raise exception 'anonymous public Brand campaign grant missing';
  end if;
end;
$$;

set role anon;
do $$
declare v_card record;
begin
  select * into v_card from public.list_public_brand_campaign_cards(
    p_brand_handle => 'shop_media_brand'
  );
  if not found or v_card.campaign_id
      <> current_setting('cosign.test.public_brand_campaign')::uuid
      or v_card.published_version <> 2
      or v_card.title <> 'Product partnership'
      or v_card.brand_handle <> 'shop_media_brand'
      or v_card.application_intake <> 'paused'
      or v_card.shop_image_path not like 'campaign-shop-media/%' then
    raise exception 'public Brand card lost published campaign state';
  end if;
  if to_jsonb(v_card) ? 'brand_workspace_id'
      or to_jsonb(v_card) ? 'owner_user_id'
      or to_jsonb(v_card) ? 'work_email' then
    raise exception 'private Brand fields leaked in public campaign card';
  end if;
  if (select count(*) from public.list_public_brand_campaign_cards(
      p_brand_handle => 'shop_media_brand'
    )) <> 2 then
    raise exception 'Brand reader did not include exactly its two public campaigns';
  end if;
  if (select count(*) from public.list_public_brand_campaign_cards(
      p_brand_handle => 'another_brand'
    )) <> 0 then
    raise exception 'campaign was returned for another Brand handle';
  end if;
  if (select title from public.list_public_brand_campaign_cards(
      p_brand_handle => 'shop_media_brand',
      p_before_at => v_card.published_at,
      p_before_id => v_card.campaign_id
    )) is distinct from 'Older public UGC' then
    raise exception 'Brand campaign cursor did not advance to its next card';
  end if;
  begin
    perform * from public.list_public_brand_campaign_cards(
      p_brand_handle => 'shop_media_brand', p_limit => 22
    );
    raise exception 'unbounded Brand campaign page limit accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_public_brand_campaign_query' then raise; end if;
  end;
  begin
    perform * from public.list_public_brand_campaign_cards(
      p_brand_handle => 'shop_media_brand', p_before_at => now()
    );
    raise exception 'half a Brand campaign cursor was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_public_brand_campaign_query' then raise; end if;
  end;
  begin
    perform * from public.list_public_brand_campaign_cards(
      p_brand_handle => ' shop_media_brand'
    );
    raise exception 'noncanonical Brand handle was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_public_brand_campaign_query' then raise; end if;
  end;
end;
$$;
reset role;

update public.campaigns set visibility = 'invite_only'
where id = current_setting('cosign.test.public_brand_campaign')::uuid;
set role anon;
do $$
begin
  if exists (select 1 from public.list_public_brand_campaign_cards(
      p_brand_handle => 'shop_media_brand'
    ) where campaign_id = current_setting('cosign.test.public_brand_campaign')::uuid) then
    raise exception 'invite-only campaign appeared on public Brand profile';
  end if;
end;
$$;
reset role;

update public.campaigns set visibility = 'public'
where id = current_setting('cosign.test.public_brand_campaign')::uuid;
update public.profiles set published_at = null
where handle = 'shop_media_brand';
set role anon;
do $$
begin
  if (select count(*) from public.list_public_brand_campaign_cards(
      p_brand_handle => 'shop_media_brand'
    )) <> 0 then
    raise exception 'unpublished Brand appeared on public profile';
  end if;
end;
$$;
reset role;

select 'public_brand_campaign_cards PASS' as result;
