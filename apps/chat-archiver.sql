-- Everything the application "chat-archiver" has in the database, and the only place it is
-- described. Applied by apply.sh; safe to run any number of times.
--
-- The lines below are read by apply.sh and consumers.sh: one "-- key: value" each, "-" for none.
--
-- role:       archiver
-- schemas:    archive, ops
-- showcase:   archive_api
-- reads:      -
-- repository: -
--
-- "reads" lists the applications whose showcase this one reads, by file name without ".sql",
-- separated by commas. apply.sh grants exactly what is listed; there is no grant to write.
--
-- The application creates and migrates its own tables, views and functions inside its schemas,
-- from its own repository. This file never touches them.

-- Role ------------------------------------------------------------------------------------------
-- The password comes from ARCHIVER_PASSWORD in .env and is set on every run, because it may
-- have changed.
\getenv archiver_password ARCHIVER_PASSWORD
\if :{?archiver_password}
\else
  do $$ begin raise exception 'ARCHIVER_PASSWORD is missing or empty in .env'; end $$;
\endif

select 'create role archiver'
where not exists (select from pg_roles where rolname = 'archiver') \gexec

alter role archiver
  login nosuperuser nocreatedb nocreaterole noreplication nobypassrls
  password :'archiver_password';

select format('grant connect on database %I to archiver', current_database()) \gexec

-- Schemas it owns ---------------------------------------------------------------------------------
-- Created here, not by the application: the role may not create schemas in the shared database.
-- A schema of that name owned by anyone else is a conflict to resolve by hand: it is never taken
-- over.
do $$
declare
  schema_name text;
begin
  foreach schema_name in array array['archive', 'ops', 'archive_api'] loop
    if exists (
      select from pg_namespace
      where nspname = schema_name and nspowner <> 'archiver'::regrole
    ) then
      raise exception 'schema "%" already exists and belongs to another role', schema_name;
    end if;
  end loop;
end $$;

create schema if not exists archive authorization archiver;
create schema if not exists ops authorization archiver;

-- Showcase ----------------------------------------------------------------------------------------
-- The only thing other applications may read: the views and functions the application puts into
-- archive_api. Readers are members of archive_api_reader; apply.sh manages the membership from
-- the "reads" lines of the other files.
create schema if not exists archive_api authorization archiver;

select 'create role archive_api_reader nologin'
where not exists (select from pg_roles where rolname = 'archive_api_reader') \gexec

-- Nobody logs in as the reader role itself: it only passes the right to read to its members.
alter role archive_api_reader
  nologin nosuperuser nocreatedb nocreaterole noreplication nobypassrls;

grant usage on schema archive_api to archive_api_reader;

-- What is there already.
grant select on all tables in schema archive_api to archive_api_reader;
revoke execute on all functions in schema archive_api from public;
grant execute on all functions in schema archive_api to archive_api_reader;

-- What the application creates there later.
alter default privileges for role archiver in schema archive_api
  grant select on tables to archive_api_reader;
alter default privileges for role archiver in schema archive_api
  grant execute on functions to archive_api_reader;
-- PostgreSQL lets everyone execute a new function. Not for this role's functions: a default set
-- for one schema cannot take that away, so it is taken away for the role as a whole.
alter default privileges for role archiver revoke execute on functions from public;

-- Extensions it needs -----------------------------------------------------------------------------
-- None.

-- Disposable test database only -------------------------------------------------------------------
-- The application's tests drop and recreate its schemas, which takes the right to create schemas.
-- apply.sh turns "disposable" on for the database it created with --test, and off everywhere else.
\if :disposable
  select format('grant create on database %I to archiver', current_database()) \gexec
\else
  select format('revoke create on database %I from archiver', current_database()) \gexec
\endif
