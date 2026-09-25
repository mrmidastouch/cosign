-- Run after the public Board card function in a disposable database. The
-- previous Shop media test created one published public Shop listing.
select set_config('cosign.test.shop_media_campaign', (
  select campaign_id::text from public.campaign_versions
  where version = 2 and title = 'Product partnership'
  limit 1
), false);
do $$
begin
  if not has_function_privilege('anon',
      'public.list_public_campaign_cards(public.cosign_campaign_type,text,timestamptz,uuid,integer)',
      'execute') then
    raise exception 'anonymous public Board read grant missing';
  end if;
end;
$$;

set role anon;
do $$
declare v_card record;
begin
  select * into v_card from public.list_public_campaign_cards(
    p_search => 'pRoDuCt PaRtNeRsHiP'
  );
  if not found or v_card.campaign_id
      <> current_setting('cosign.test.shop_media_campaign')::uuid
      or v_card.title <> 'Product partnership'
      or v_card.published_version <> 2
      or v_card.campaign_type <> 'tiktok_shop'
      or v_card.brand_handle <> 'shop_media_brand'
      or v_card.brand_display_name <> 'Shop Media Brand'
      or v_card.shop_image_path not like 'campaign-shop-media/%' then
    raise exception 'public Board card lost its pinned campaign or Brand identity';
  end if;
  if to_jsonb(v_card) ? 'brand_workspace_id'
      or to_jsonb(v_card) ? 'owner_user_id'
      or to_jsonb(v_card) ? 'work_email' then
    raise exception 'private Brand fields leaked in public Board card';
  end if;
  if (select count(*) from public.list_public_campaign_cards(
      p_kind => 'ugc', p_search => 'Product partnership'
    )) <> 0 then
    raise exception 'category filter returned a Shop campaign for UGC';
  end if;
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Product partnership',
      p_before_at => v_card.published_at,
      p_before_id => v_card.campaign_id
    )) <> 0 then
    raise exception 'Board cursor repeated the same card';
  end if;
  begin
    perform * from public.list_public_campaign_cards(p_limit => 51);
    raise exception 'unbounded Board page limit accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_public_campaign_query' then raise; end if;
  end;
  begin
    perform * from public.list_public_campaign_cards(
      p_before_at => now()
    );
    raise exception 'half a Board cursor was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_public_campaign_query' then raise; end if;
  end;
end;
$$;
reset role;

-- A newer private draft must not replace the version pinned to the listing.
insert into public.campaign_versions (
  campaign_id, version, kind, title, brief
) select c.id, 3, c.kind, 'Unpublished revised title', 'Private draft copy'
  from public.campaigns c
  where c.id = current_setting('cosign.test.shop_media_campaign')::uuid;
update public.campaigns set latest_version = 3
where id = current_setting('cosign.test.shop_media_campaign')::uuid;
set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Unpublished revised title'
    )) <> 0 then
    raise exception 'newer private draft leaked into public Board search';
  end if;
  if (select title from public.list_public_campaign_cards(
      p_search => 'Product partnership'
    ) limit 1) <> 'Product partnership' then
    raise exception 'public Board card did not keep its published title';
  end if;
end;
$$;
reset role;

-- Application intake is separate from listing visibility.
update public.campaigns set application_intake = 'paused'
where id = current_setting('cosign.test.shop_media_campaign')::uuid;
set role anon;
do $$
begin
  if (select application_intake from public.list_public_campaign_cards(
      p_search => 'Product partnership'
    ) limit 1) <> 'paused' then
    raise exception 'paused application intake hid or changed the listing';
  end if;
end;
$$;
reset role;

update public.campaigns set visibility = 'invite_only'
where id = current_setting('cosign.test.shop_media_campaign')::uuid;
set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Product partnership'
    )) <> 0 then
    raise exception 'invite-only campaign appeared on public Board';
  end if;
end;
$$;
reset role;

update public.campaigns set visibility = 'public', state = 'paused'
where id = current_setting('cosign.test.shop_media_campaign')::uuid;
set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Product partnership'
    )) <> 0 then
    raise exception 'non-published campaign state appeared on Board';
  end if;
end;
$$;
reset role;

update public.campaigns set state = 'published'
where id = current_setting('cosign.test.shop_media_campaign')::uuid;
update public.profiles p set published_at = null
from public.brand_workspaces w
where p.id = w.profile_id
  and w.id = (
    select c.brand_workspace_id from public.campaigns c
    where c.id = current_setting('cosign.test.shop_media_campaign')::uuid
  );
set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Product partnership'
    )) <> 0 then
    raise exception 'unpublished Brand appeared on public Board';
  end if;
end;
$$;
reset role;

select 'public_campaign_cards PASS' as result;
