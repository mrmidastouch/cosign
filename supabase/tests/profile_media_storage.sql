-- Run after the profile media Storage migration in a disposable database.
do $$
begin
  if (select count(*) from storage.buckets
      where id in ('public-profile-media', 'brand-public-media')
        and public = false and file_size_limit = 5242880
        and allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']::text[]) <> 2 then
    raise exception 'private image buckets are misconfigured';
  end if;
  if has_function_privilege('anon',
      'public.register_profile_media(uuid,text,text,uuid)', 'execute') then
    raise exception 'anonymous registration grant exists';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000019'),
  ('00000000-0000-0000-0000-000000000020');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000019', false);
set role authenticated;
select public.begin_creator_signup('media_creator', 'Media Creator');
do $$
declare
  v_profile uuid;
  v_name text;
  v_path text;
begin
  select profile_id into v_profile from public.creator_accounts
    where user_id = auth.uid();
  v_name := v_profile::text || '/60000000-0000-0000-0000-000000000019.png';
  v_path := 'public-profile-media/' || v_name;
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('public-profile-media', v_name, auth.uid()::text,
      '{"mimetype":"image/png"}'::jsonb);
  if (select count(*) from storage.objects where name = v_name) <> 1 then
    raise exception 'creator cannot read own new object';
  end if;
  begin
    insert into storage.objects (bucket_id, name, owner_id)
      values ('brand-public-media', v_name, auth.uid()::text);
    raise exception 'creator uploaded to brand bucket';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects (bucket_id, name, owner_id)
      values ('public-profile-media',
        '00000000-0000-0000-0000-000000000020/60000000-0000-0000-0000-000000000029.png',
        auth.uid()::text);
    raise exception 'creator uploaded under another profile';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects (bucket_id, name, owner_id)
      values ('public-profile-media',
        v_profile::text || '/other.png', auth.uid()::text);
    raise exception 'non-UUID object filename accepted';
  exception when insufficient_privilege then null;
  end;
  if public.register_profile_media(v_profile, 'public-profile-media', v_name,
      '70000000-0000-0000-0000-000000000019') <> v_path then
    raise exception 'creator media registration failed';
  end if;
  if public.register_profile_media(v_profile, 'public-profile-media', v_name,
      '70000000-0000-0000-0000-000000000019') <> v_path then
    raise exception 'creator registration retry failed';
  end if;
  begin
    perform public.register_profile_media(v_profile, 'public-profile-media',
      v_profile::text || '/60000000-0000-0000-0000-000000000029.png',
      '70000000-0000-0000-0000-000000000019');
    raise exception 'request ID reused for different object';
  exception when unique_violation then
    if sqlerrm <> 'profile_media_request_conflict' then raise; end if;
  end;
  begin
    update storage.objects set name = 'moved.png' where name = v_name;
    if found then raise exception 'client moved registered object'; end if;
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('cosign.test.media_creator_id',
  (select id::text from public.profiles where handle = 'media_creator'), false);
-- A service-created object with somebody else's owner_id cannot be claimed.
insert into storage.objects (bucket_id, name, owner_id)
select 'public-profile-media',
  id::text || '/60000000-0000-0000-0000-000000000039.png',
  '00000000-0000-0000-0000-000000000020'
from public.profiles where handle = 'media_creator';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000019', false);
set role authenticated;
do $$
declare v_profile uuid;
begin
  select profile_id into v_profile from public.creator_accounts
    where user_id = auth.uid();
  begin
    perform public.register_profile_media(v_profile, 'public-profile-media',
      v_profile::text || '/60000000-0000-0000-0000-000000000039.png',
      '70000000-0000-0000-0000-000000000039');
    raise exception 'claimed another owner Storage object';
  exception when insufficient_privilege then
    if sqlerrm <> 'profile_media_object_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000020', false);
set role authenticated;
select public.begin_brand_signup('media_brand', 'Media Brand');
do $$
declare
  v_profile uuid;
  v_name text;
begin
  select profile_id into v_profile from public.brand_workspaces
    where created_by_user_id = auth.uid()
    order by created_at desc limit 1;
  v_name := v_profile::text || '/60000000-0000-0000-0000-000000000020.jpg';
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('brand-public-media', v_name, auth.uid()::text,
      '{"mimetype":"image/jpeg"}'::jsonb);
  if public.register_profile_media(v_profile, 'brand-public-media', v_name,
      '70000000-0000-0000-0000-000000000020')
      <> 'brand-public-media/' || v_name then
    raise exception 'brand media registration failed';
  end if;
  begin
    perform public.register_profile_media(v_profile, 'public-profile-media', v_name,
      '70000000-0000-0000-0000-000000000021');
    raise exception 'brand registered creator bucket';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.register_profile_media(
      current_setting('cosign.test.media_creator_id')::uuid,
      'public-profile-media',
      current_setting('cosign.test.media_creator_id')
        || '/60000000-0000-0000-0000-000000000019.png',
      '70000000-0000-0000-0000-000000000022');
    raise exception 'brand registered other owner media';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('cosign.test.media_brand_id',
  (select id::text from public.profiles where handle = 'media_brand'), false);
update public.brand_memberships m set revoked_at = now()
from public.brand_workspaces w
join public.profiles p on p.id = w.profile_id
where m.workspace_id = w.id and p.handle = 'media_brand'
  and m.user_id = '00000000-0000-0000-0000-000000000020';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000020', false);
set role authenticated;
do $$
declare v_profile uuid;
begin
  v_profile := current_setting('cosign.test.media_brand_id')::uuid;
  if (select count(*) from storage.objects where bucket_id = 'brand-public-media') <> 0 then
    raise exception 'revoked brand member can still read private Storage object';
  end if;
  begin
    insert into storage.objects (bucket_id, name, owner_id)
      values ('brand-public-media',
        v_profile::text || '/60000000-0000-0000-0000-000000000030.jpg',
        auth.uid()::text);
    raise exception 'revoked brand owner uploaded an object';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.register_profile_media(v_profile, 'brand-public-media',
      v_profile::text || '/60000000-0000-0000-0000-000000000020.jpg',
      '70000000-0000-0000-0000-000000000020');
    raise exception 'revoked brand owner reconciled media';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_owner_membership_required' then raise; end if;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  if (select count(*) from storage.objects
      where bucket_id in ('public-profile-media', 'brand-public-media')) <> 0 then
    raise exception 'anonymous user saw unpublished media';
  end if;
end;
$$;
reset role;

update public.profiles p set avatar_path = 'public-profile-media/' || p.id::text
  || '/60000000-0000-0000-0000-000000000019.png', published_at = now()
where p.handle = 'media_creator';
update public.profiles p set avatar_path = 'brand-public-media/' || p.id::text
  || '/60000000-0000-0000-0000-000000000020.jpg', published_at = now()
where p.handle = 'media_brand';

set role anon;
do $$
begin
  if (select count(*) from storage.objects
      where bucket_id in ('public-profile-media', 'brand-public-media')) <> 2 then
    raise exception 'published profile images are not readable';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'profile_media_registered'
        and actor_user_id in (
          '00000000-0000-0000-0000-000000000019',
          '00000000-0000-0000-0000-000000000020'
        )) <> 2 then
    raise exception 'media registration audit missing or duplicated';
  end if;
end;
$$;

select 'profile_media_storage PASS' as result;
