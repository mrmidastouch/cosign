-- A confirmation retry for an already-recorded request must return its state,
-- even when the original reauthentication window has elapsed. The first
-- transition from requested to confirmed still requires recent authentication.
create or replace function public.confirm_my_account_deletion(
  p_request_id uuid,
  p_confirmation text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_request cosign_private.account_deletion_requests%rowtype;
  v_preflight jsonb;
  v_now timestamptz := pg_catalog.now();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_request_id is null or p_confirmation is distinct from 'DELETE MY COSIGN ACCOUNT' then
    raise exception 'invalid_deletion_confirmation' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || ':account-deletion', 0)
  );
  select * into v_request
    from cosign_private.account_deletion_requests request
    where request.owner_user_id = v_actor
      and request.request_id = p_request_id
    for update;
  if not found then
    raise exception 'deletion_request_unavailable' using errcode = '42501';
  end if;
  if v_request.status = 'cancelled' then
    raise exception 'deletion_request_cancelled' using errcode = '55000';
  end if;

  if v_request.status = 'requested' then
    if not cosign_private.current_user_recently_reauthenticated() then
      raise exception 'account_deletion_reauthentication_required' using errcode = '42501';
    end if;

    v_preflight := cosign_private.account_deletion_preflight_for(v_actor);
    if coalesce((v_preflight ->> 'eligible')::boolean, false) is not true then
      raise exception 'account_deletion_preflight_blocked' using errcode = '55000';
    end if;

    update cosign_private.account_deletion_requests request
      set status = 'confirmed_pending_review',
          confirmed_at = v_now,
          cancellation_deadline_at = v_now + interval '30 days',
          confirmation_version = '2026-10-29.v3'
      where request.request_id = p_request_id
      returning * into v_request;

    insert into cosign_private.account_deletion_storage_manifest (
      request_id, owner_user_id, bucket_id, object_name
    )
      select p_request_id, v_actor, object.bucket_id, object.name
      from storage.objects object
      where object.owner_id = v_actor::text
        and object.bucket_id in (
          'public-profile-media', 'brand-public-media', 'campaign-shop-media'
        )
        and not exists (
          select 1 from public.profile_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
            and media.owner_user_id <> v_actor
        )
        and not exists (
          select 1 from public.campaign_shop_media_records media
          where media.bucket_id = object.bucket_id
            and media.storage_path = object.bucket_id || '/' || object.name
        )
      on conflict (request_id, bucket_id, object_name) do nothing;

    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'account_deletion_confirmed', 'account_deletion_request',
      p_request_id, p_request_id,
      pg_catalog.jsonb_build_object(
        'status', 'confirmed_pending_review',
        'cancellation_deadline_at', v_now + interval '30 days'
      )
    );
  end if;

  return cosign_private.account_deletion_status_for(v_actor, p_request_id);
end;
$$;

revoke all on function public.confirm_my_account_deletion(uuid, text)
  from public, anon, authenticated;
grant execute on function public.confirm_my_account_deletion(uuid, text)
  to authenticated;
comment on function public.confirm_my_account_deletion(uuid, text) is
  'Requires fresh authentication and a clear server preflight for the first confirmation. A same-owner retry returns the existing state without repeating the confirmation transition.';
