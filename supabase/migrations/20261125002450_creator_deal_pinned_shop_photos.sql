-- A public listing update changes the public gallery. The Creator's accepted
-- deal can still show the registered images from its immutable brief version.
create function cosign_private.can_read_creator_deal_shop_photo(p_object_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.campaign_shop_images image
    join public.campaign_shop_media_records media
      on media.campaign_id = image.campaign_id
      and media.storage_path = image.storage_path
    join public.deals deal
      on deal.campaign_id = image.campaign_id
      and deal.campaign_version = image.version
    where image.storage_path = 'campaign-shop-media/' || p_object_name
      and deal.creator_user_id = (select auth.uid())
  );
$$;
revoke all on function cosign_private.can_read_creator_deal_shop_photo(text)
  from public, anon, authenticated, service_role;
grant execute on function cosign_private.can_read_creator_deal_shop_photo(text)
  to authenticated;

create policy cosign_shop_media_creator_deal_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'campaign-shop-media'
    and cosign_private.can_read_creator_deal_shop_photo(name)
  );
