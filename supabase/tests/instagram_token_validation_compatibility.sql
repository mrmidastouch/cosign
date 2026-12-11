-- The installed Instagram token check must avoid invalid large regex bounds.
do $$
declare
  v_function text := pg_catalog.pg_get_functiondef(
    'public.store_instagram_oauth_connection(text,text,text,text,text,text,timestamptz,text[])'::regprocedure
  );
begin
  if pg_catalog.strpos(v_function, '{16,16384}') > 0
      or pg_catalog.strpos(v_function,
        'pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384') = 0 then
    raise exception 'Instagram encrypted-token validation is not PostgreSQL-compatible';
  end if;
end;
$$;

