# Applications

What an application's file in `apps/` holds, what its role may do, and how to check it. The steps
are in the [README](../README.md#connect-an-application).

## The file

The file name without `.sql` is the application's name: lower-case letters, digits, `-` and `_`.
At the top stands a header that the scripts read, one `-- key: value` per line, with `-` for none:

| Key | Value | Read by |
|---|---|---|
| `role` | the role the application logs in with | `apply.sh` |
| `schemas` | the schemas it owns; for people, no script reads it | |
| `showcase` | the schema it opens to the others | `apply.sh` |
| `reads` | the applications whose showcase it reads, by name, separated by commas | `apply.sh`, `consumers.sh` |
| `repository` | its GitHub repository as `owner/name`, to open an issue there when a showcase it reads is changing | `consumers.sh` |

`apply.sh` stops before it changes anything when `role`, `showcase` or `reads` is missing, empty or
given twice, when two files declare the same showcase, or when `reads` names an application that
has no file or no showcase.

Keep every section of the file, even when it stays empty: the file is the one place that shows
what the application has in the database. An application that opens nothing to the others writes
`-- showcase: -` and drops the showcase section.

## How it is applied

`apply.sh` runs `platform/*.sql` and then `apps/*.sql` in name order, each file in one transaction,
then grants the reads the files declare, and stops at the first error. Running it again without
changes alters nothing. Nothing is ever applied automatically when the volume is created:
`apply.sh` is the only path.

So the file must be safe to run again. Follow the patterns already in it: create the role only if
it is missing, set its attributes and password every time, refuse a schema that already belongs to
another role, then `create schema if not exists`.

The name of the password variable must end in `_PASSWORD`. The password is set on every run: to
change it, edit `.env` and run `./apply.sh`. The server is not restarted.

## What the role gets

It logs in, connects to the shared database, and owns its schemas. It is not a superuser, cannot
create databases, roles or schemas, and has no access to `public`.

Because it cannot create schemas, an application's migrations must not run `create schema`, not
even `create schema if not exists`: PostgreSQL checks the right to create before it looks whether
the schema is already there. A new schema is a line in the application's file here.

What every role can still see is the system catalogue: the names of databases, roles, schemas,
tables and columns, and the text of views and functions. Never the rows.

## A database for tests

Application tests that drop and recreate schemas need a database that may be destroyed. On a
development machine set `TEST_DATABASE_NAME` in `.env` and run:

```sh
./apply.sh --test
```

It creates that database if it is missing, marks it as disposable, and applies the same files to
it; there, and only there, application roles may create schemas. It refuses a database that exists
without the mark. A server has no `TEST_DATABASE_NAME`, so it cannot get a test database by
accident. Run `./apply.sh --test` again whenever the files change.

## Checking the access rules

Run these after `./apply.sh`. They connect over the network `apps-net` exactly as an application
does. (Connections made with `docker compose exec` from inside the `db` container are not asked for
a password, so they prove nothing about one.)

```sh
as_app() {  # as_app <role> <password> <database> <sql>
  MSYS_NO_PATHCONV=1 docker run --rm --network apps-net -e PGPASSWORD="$2" postgres:17-trixie \
    psql -X -h db -U "$1" -d "$3" -c "$4"
}

as_app archiver '<password>' '<database>' 'create table archive.probe (i int); drop table archive.probe'
# works: CREATE TABLE, DROP TABLE

as_app archiver '<password>' '<database>' 'create table public.probe (i int)'
# ERROR:  permission denied for schema public

as_app archiver '<password>' '<database>' 'create schema probe'
# ERROR:  permission denied for database <database>

as_app archiver '<password>' postgres 'select 1'
# FATAL:  permission denied for database "postgres"

as_app archiver 'not-the-password' '<database>' 'select 1'
# FATAL:  password authentication failed for user "archiver"
```

A schema of another application answers `permission denied for schema ...` in the same way.
