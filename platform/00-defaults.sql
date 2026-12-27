-- Closes what PostgreSQL leaves open to every role by default. Applied by apply.sh to each
-- database it manages; safe to run any number of times.
--
-- After this file a role can connect to a database and use a schema only where its own file in
-- apps/ says so.

-- This database: no connecting and no temporary tables for PUBLIC.
select format('revoke all on database %I from public', current_database()) \gexec

-- The schema "public" belongs to no application, so nobody uses it.
revoke all on schema public from public;

-- The maintenance databases are not a back door either.
revoke all on database postgres from public;
revoke all on database template1 from public;
