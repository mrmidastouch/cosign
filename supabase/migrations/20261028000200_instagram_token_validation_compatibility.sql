-- Repair oversized POSIX regex quantifiers in Instagram token validation.
-- PostgreSQL limits regex repetition bounds; validate the character set and
-- length separately so tokens up to the existing 16 KiB cap remain accepted.
-- Forward-safe: no data is rewritten and service-role grants stay unchanged.
do $$
declare
  v_function text := pg_catalog.pg_get_functiondef(
    'public.store_instagram_oauth_connection(text,text,text,text,text,text,timestamptz,text[])'::regprocedure
  );
  v_corrected text;
begin
  v_corrected := pg_catalog.replace(
    v_function,
    'p_encrypted_tokens !~ ''^[A-Za-z0-9_-]{16,16384}$''',
    '(p_encrypted_tokens !~ ''^[A-Za-z0-9_-]+$'' or pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384)'
  );

  if v_corrected = v_function
      and pg_catalog.strpos(v_function,
        'pg_catalog.char_length(p_encrypted_tokens) not between 16 and 16384') = 0 then
    raise exception 'Instagram token validation source did not match the expected installed function';
  end if;

  if v_corrected <> v_function then
    execute v_corrected;
  end if;
end;
$$;

