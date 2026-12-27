-- A login for a person who looks at the data: reads every table and view of every application,
-- present and future, and can change nothing. Belongs to no application. Applied by apply.sh;
-- safe to run any number of times.
--
-- Optional per machine: it exists as a login only where VIEWER_PASSWORD is set in .env.
-- Remove the variable and run apply.sh again, and the login is closed.
--
-- It reads application tables directly, not only showcases. Never give this role, or what it is
-- a member of, to an application.

\getenv viewer_password VIEWER_PASSWORD
\if :{?viewer_password}
  select :'viewer_password' <> '' as viewer_enabled \gset
\else
  \set viewer_enabled false
\endif

\if :viewer_enabled
  select 'create role viewer'
  where not exists (select from pg_roles where rolname = 'viewer') \gexec

  -- The role must be nothing but a reader. If it was given anything else by hand, stop: that is
  -- for a person to look at, not to be silently kept or silently removed.
  do $$
  begin
    if exists (
      select from pg_auth_members
      where member = 'viewer'::regrole and roleid <> 'pg_read_all_data'::regrole
    ) then
      raise exception 'role "viewer" is a member of a role other than pg_read_all_data';
    end if;
    -- pg_shdepend knows everything a role owns ('o') and every object it was granted a privilege
    -- on ('a'), of any kind and in any database. The only grant this file makes is on databases.
    if exists (
      select from pg_shdepend
      where refclassid = 'pg_authid'::regclass and refobjid = 'viewer'::regrole
        and (deptype = 'o' or (deptype = 'a' and classid <> 'pg_database'::regclass))
    ) then
      raise exception 'role "viewer" owns something or was granted a privilege directly';
    end if;
    if has_database_privilege('viewer', current_database(), 'CREATE')
       or has_database_privilege('viewer', current_database(), 'TEMPORARY') then
      raise exception 'role "viewer" may create in this database';
    end if;
  end $$;

  alter role viewer
    login nosuperuser nocreatedb nocreaterole noreplication nobypassrls
    password :'viewer_password';

  select format('grant connect on database %I to viewer', current_database()) \gexec

  -- Built into PostgreSQL: SELECT on every table, view and sequence and USAGE on every schema,
  -- including the ones created later. It grants no right to write and none to execute functions.
  grant pg_read_all_data to viewer;

  -- A guard against accidents in an interactive client, not the boundary. The boundary is that
  -- the role has no privilege to write anything.
  alter role viewer set default_transaction_read_only = on;
\else
  -- No password on this machine: nobody logs in as viewer, and whoever is logged in is put out.
  select 'alter role viewer nologin'
  where exists (select from pg_roles where rolname = 'viewer') \gexec

  select count(pg_terminate_backend(pid)) as viewer_sessions_closed
  from pg_stat_activity where usename = 'viewer' \gset
\endif
