-- Run after the Shop product-media migration in a disposable database.
do $$
begin
  if not exists (
    select 1 from storage.buckets
    where id = 'campaign-shop-media' and public = false
      and file_size_limit = 5242880
      and allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']::text[]
  ) then raise exception 'Shop media bucket is misconfigured'; end if;
  if has_function_privilege('anon',
      'public.register_shop_campaign_media(uuid,text,uuid)', 'execute')
      or has_table_privilege('authenticated',
        'public.campaign_shop_media_records', 'select') then
    raise exception 'Shop media private access leaked';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000031'),
  ('00000000-0000-0000-0000-000000000032');

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000031', false);
set role authenticated;
select public.begin_brand_signup('shop_media_brand', 'Shop Media Brand');
do $$
declare
  v_workspace uuid;
  v_campaign uuid;
  v_name text;
  v_path text;
  v_unreferenced_name text;
  v_version integer;
begin
  select id into v_workspace from public.brand_workspaces
    where created_by_user_id = auth.uid()
    order by created_at desc limit 1;
  v_campaign := public.create_campaign_draft(
    v_workspace, 'tiktok_shop', 'public',
    '51000000-0000-0000-0000-000000000031'
  );
  perform set_config('cosign.test.shop_media_campaign', v_campaign::text, false);
  v_name := v_campaign::text || '/52000000-0000-0000-0000-000000000031.png';
  v_path := 'campaign-shop-media/' || v_name;

  insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('campaign-shop-media', v_name, auth.uid()::text,
      '{"mimetype":"image/png"}'::jsonb);
  if public.register_shop_campaign_media(v_campaign, v_name,
      '53000000-0000-0000-0000-000000000031') <> v_path then
    raise exception 'Shop image registration failed';
  end if;
  if public.register_shop_campaign_media(v_campaign, v_name,
      '53000000-0000-0000-0000-000000000031') <> v_path then
    raise exception 'Shop image exact retry failed';
  end if;
  begin
    perform public.register_shop_campaign_media(v_campaign,
      v_campaign::text || '/52000000-0000-0000-0000-000000000032.png',
      '53000000-0000-0000-0000-000000000031');
    raise exception 'changed Shop image request key was accepted';
  exception when unique_violation then
    if sqlerrm <> 'shop_media_request_conflict' then raise; end if;
  end;
  begin
    perform public.register_shop_campaign_media(v_campaign, v_name,
      '53000000-0000-0000-0000-000000000033');
    raise exception 'same object was registered twice';
  exception when unique_violation then
    if sqlerrm <> 'shop_media_already_registered' then raise; end if;
  end;
  begin
    perform public.save_shop_campaign_draft(
      v_campaign, 1, '54000000-0000-0000-0000-000000000031',
      p_title => 'Product partnership',
      p_product_image_paths => array[
        'campaign-shop-media/' || v_campaign::text
          || '/52000000-0000-0000-0000-000000000034.png'
      ]
    );
    raise exception 'unregistered Shop image entered a saved version';
  exception when insufficient_privilege then
    if sqlerrm <> 'unregistered_shop_product_image' then raise; end if;
  end;
  v_version := public.save_shop_campaign_draft(
    v_campaign, 1, '54000000-0000-0000-0000-000000000032',
    p_title => 'Product partnership',
    p_product_image_paths => array[v_path]
  );
  if v_version <> 2 then raise exception 'registered image draft did not save'; end if;
  if (select count(*) from public.campaign_shop_images
      where campaign_id = v_campaign and version = 2
        and storage_path = v_path) <> 1 then
    raise exception 'saved Shop gallery does not contain registered object';
  end if;
  v_unreferenced_name := v_campaign::text
    || '/52000000-0000-0000-0000-000000000036.jpg';
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('campaign-shop-media', v_unreferenced_name, auth.uid()::text,
      '{"mimetype":"image/jpeg"}'::jsonb);
  perform public.register_shop_campaign_media(v_campaign,
    v_unreferenced_name, '53000000-0000-0000-0000-000000000036');
end;
$$;
reset role;

-- A trusted server fixture can insert metadata that the real Storage API
-- bucket would reject. Registration must still refuse the wrong owner/type.
insert into storage.objects (bucket_id, name, owner_id, metadata)
select 'campaign-shop-media',
  current_setting('cosign.test.shop_media_campaign')
    || '/52000000-0000-0000-0000-000000000037.png',
  '00000000-0000-0000-0000-000000000032',
  '{"mimetype":"image/png"}'::jsonb;
insert into storage.objects (bucket_id, name, owner_id, metadata)
select 'campaign-shop-media',
  current_setting('cosign.test.shop_media_campaign')
    || '/52000000-0000-0000-0000-000000000038.png',
  '00000000-0000-0000-0000-000000000031',
  '{"mimetype":"text/plain"}'::jsonb;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000031', false);
set role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.shop_media_campaign')::uuid;
begin
  begin
    perform public.register_shop_campaign_media(v_campaign,
      v_campaign::text || '/52000000-0000-0000-0000-000000000037.png',
      '53000000-0000-0000-0000-000000000037');
    raise exception 'another owner Storage object was registered';
  exception when insufficient_privilege then
    if sqlerrm <> 'shop_media_object_unavailable' then raise; end if;
  end;
  begin
    perform public.register_shop_campaign_media(v_campaign,
      v_campaign::text || '/52000000-0000-0000-0000-000000000038.png',
      '53000000-0000-0000-0000-000000000038');
    raise exception 'non-image Storage metadata was registered';
  exception when insufficient_privilege then
    if sqlerrm <> 'shop_media_object_unavailable' then raise; end if;
  end;
  begin
    perform public.register_shop_campaign_media(v_campaign,
      v_campaign::text || '/invalid.svg',
      '53000000-0000-0000-0000-000000000039');
    raise exception 'invalid Shop object name was registered';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_shop_media_request' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'shop_media_registered'
        and subject_id = current_setting('cosign.test.shop_media_campaign')::uuid) <> 2 then
    raise exception 'Shop media registration audit duplicated or missing';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000032', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.shop_media_campaign')::uuid;
begin
  begin
    insert into storage.objects (bucket_id, name, owner_id, metadata)
      values ('campaign-shop-media',
        v_campaign::text || '/52000000-0000-0000-0000-000000000035.png',
        auth.uid()::text, '{"mimetype":"image/png"}'::jsonb);
    raise exception 'outsider uploaded Shop media';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.register_shop_campaign_media(v_campaign,
      v_campaign::text || '/52000000-0000-0000-0000-000000000031.png',
      '53000000-0000-0000-0000-000000000035');
    raise exception 'outsider registered Shop media';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  if (select count(*) from storage.objects
      where bucket_id = 'campaign-shop-media') <> 0 then
    raise exception 'draft Shop media exposed anonymously';
  end if;
end;
$$;
reset role;

-- A published campaign without a published Brand cannot expose its product
-- images. These direct state changes are test fixtures, not product RPCs.
update public.campaigns set state = 'published',
    published_version = 2, published_at = now()
where id = current_setting('cosign.test.shop_media_campaign')::uuid;

set role anon;
do $$
begin
  if (select count(*) from storage.objects
      where bucket_id = 'campaign-shop-media') <> 0 then
    raise exception 'unpublished Brand exposed Shop media';
  end if;
end;
$$;
reset role;

update public.profiles p set published_at = now()
from public.brand_workspaces w
where p.id = w.profile_id
  and w.id = (
    select c.brand_workspace_id from public.campaigns c
    where c.id = current_setting('cosign.test.shop_media_campaign')::uuid
  );

set role anon;
do $$
begin
  if (select count(*) from storage.objects
      where bucket_id = 'campaign-shop-media') <> 1 then
    raise exception 'only referenced published Shop media should be public';
  end if;
end;
$$;
reset role;

update public.brand_memberships m set revoked_at = now()
from public.campaigns c
where m.workspace_id = c.brand_workspace_id
  and c.id = current_setting('cosign.test.shop_media_campaign')::uuid
  and m.user_id = '00000000-0000-0000-0000-000000000031';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000031', false);
set role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.shop_media_campaign')::uuid;
begin
  if (select count(*) from storage.objects
      where bucket_id = 'campaign-shop-media'
        and name = v_campaign::text
          || '/52000000-0000-0000-0000-000000000036.jpg') <> 0 then
    raise exception 'revoked owner can still read unreferenced Shop media';
  end if;
  begin
    perform public.register_shop_campaign_media(v_campaign,
      v_campaign::text || '/52000000-0000-0000-0000-000000000031.png',
      '53000000-0000-0000-0000-000000000031');
    raise exception 'revoked owner retried Shop media registration';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
end;
$$;
reset role;

select 'campaign_shop_media_storage PASS' as result;
