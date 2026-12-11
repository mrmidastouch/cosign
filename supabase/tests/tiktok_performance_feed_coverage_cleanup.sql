-- Remove the committed synthetic pre-migration fixture from the disposable DB.
delete from auth.users where id = '67000000-0000-4000-8000-000000000001';
