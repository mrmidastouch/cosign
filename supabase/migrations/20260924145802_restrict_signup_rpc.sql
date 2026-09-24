-- Remove Supabase's explicit default anon EXECUTE grant from signup RPCs.
-- Forward intent: anonymous callers cannot invoke privileged signup entry points.
-- Backfill: none; no data changes.
-- RLS: unchanged; functions still require auth.uid() and are callable by
-- authenticated users only. Table write grants remain closed.
-- Indexes: none.
-- Repair: a later migration can restore a grant if the contract changes.
-- Test: local_auth_stub.sql models Supabase's default function grants, and
-- begin_signup.sql asserts anon cannot execute either RPC.

revoke all on function public.begin_creator_signup(text, text) from public, anon;
revoke all on function public.begin_brand_signup(text, text) from public, anon;
