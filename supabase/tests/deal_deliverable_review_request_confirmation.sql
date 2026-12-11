-- Run after 20261106000400_deal_deliverable_review_request_confirmation.sql.
-- Reuse the synthetic review event created by the earlier deliverable
-- workflow fixture; this is read-only and verifies the exact retry key.
do $$
declare
  v_actor uuid;
  v_deal uuid;
  v_deliverable uuid;
  v_request uuid;
begin
  select event.actor_user_id, item.deal_id, item.id, event.request_id
    into v_actor, v_deal, v_deliverable, v_request
  from public.deal_deliverable_review_events event
  join public.deal_deliverables item on item.id = event.deliverable_id
  order by event.occurred_at desc, event.id desc
  limit 1;
  if v_actor is null or v_deal is null or v_deliverable is null
      or v_request is null then
    raise exception 'deliverable review fixture is missing';
  end if;
  perform pg_catalog.set_config('cosign.test.review_actor', v_actor::text, false);
  perform pg_catalog.set_config('cosign.test.review_deal', v_deal::text, false);
  perform pg_catalog.set_config('cosign.test.review_deliverable', v_deliverable::text, false);
  perform pg_catalog.set_config('cosign.test.review_request', v_request::text, false);
  perform pg_catalog.set_config('request.jwt.claim.sub', v_actor::text, false);
end;
$$;

set role authenticated;
do $$
declare
  v_history jsonb;
  v_request uuid := current_setting('cosign.test.review_request')::uuid;
begin
  select item.review_history into v_history
  from public.list_deal_deliverables(
    current_setting('cosign.test.review_deal')::uuid
  ) item
  where item.deliverable_id =
    current_setting('cosign.test.review_deliverable')::uuid;
  if not found or not coalesce(
      v_history @> pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'request_id', v_request, 'by_me', true
      )), false
    ) then
    raise exception 'authorized review history omitted its exact request ID';
  end if;
end;
$$;
reset role;

select 'deal_deliverable_review_request_confirmation PASS' as result;
