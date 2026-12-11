-- Reproduce the whitespace variation observed in the deployed UGC writer.
-- The following migration must still replace exactly the owner-only guard.
do $fixture$
declare
  v_definition text := pg_catalog.pg_get_functiondef(
    'public.save_ugc_campaign_draft_with_creator_requirements(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,integer,jsonb,text[],text,integer,text)'::pg_catalog.regprocedure
  );
  v_before text := 'and membership.user_id = v_actor and membership.role = ''owner''';
  v_after text := E'and membership.user_id = v_actor\n                    and membership.role = ''owner''';
begin
  if pg_catalog.strpos(v_definition, v_before) = 0 then
    raise exception 'UGC formatting fixture no longer matches the original guard';
  end if;
  execute pg_catalog.replace(v_definition, v_before, v_after);
end;
$fixture$;
