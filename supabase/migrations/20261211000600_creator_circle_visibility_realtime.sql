-- Expire open Circle caches when a block changes, including between Creators
-- who were never friends. The private event carries no actor or room details.
create or replace function cosign_private.advance_creator_circle_visibility_revision()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_blocker uuid;
  v_blocked uuid;
  v_recipient uuid;
begin
  if tg_op = 'INSERT' then
    v_blocker := new.blocker_user_id;
    v_blocked := new.blocked_user_id;
  else
    v_blocker := old.blocker_user_id;
    v_blocked := old.blocked_user_id;
  end if;

  insert into cosign_private.creator_circle_visibility_revisions (user_id, revision)
    select actor.id, pg_catalog.gen_random_uuid() from auth.users actor
    where actor.id in (v_blocker, v_blocked)
    order by actor.id
  on conflict (user_id) do update set revision = excluded.revision;

  if pg_catalog.to_regprocedure('realtime.send(jsonb,text,text,boolean)') is not null then
    for v_recipient in
      select actor.id from auth.users actor where actor.id in (v_blocker, v_blocked)
    loop
      begin
        execute 'select realtime.send($1, $2, $3, $4)'
          using '{}'::jsonb, 'creator_circle_visibility_changed',
            'user:' || v_recipient::text || ':notifications', true;
      exception when others then
        -- A broadcast failure must not roll back a block or its revision.
        null;
      end;
    end loop;
  end if;
  return null;
end;
$$;

revoke all on function cosign_private.advance_creator_circle_visibility_revision()
  from public, anon, authenticated, service_role;
