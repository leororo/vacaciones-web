-- Solo para pruebas en local: lo que Supabase ya trae de serie
create role anon nologin;
create role authenticated nologin;
create schema extensions;
grant usage on schema extensions to public;
