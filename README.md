# PostgresPlatform

One PostgreSQL 17 server for several applications, each living in its own repository.

This repository describes the server itself and everything the applications share: roles, schemas,
access rights. The tables are created by the applications, each in its own schemas. There is no
data here, no passwords and no addresses: the settings live in the file `.env` on the machine
where the database runs.

## What it is for

When several small applications run on one server, the database usually goes one of two ways:

- each application gets its own PostgreSQL, and then each one needs its own memory, its own
  updates and its own backups;
- all of them go into one database, and then they read and change each other's tables, and an
  edit in one project breaks another.

Here there is one server, but each application sees only what is its own:

- a new application is connected with one SQL file;
- it creates its tables itself, from its own repository, and waits for nobody;
- it can read another application's data only when the owner of that data has opened it;
- the server can pick up changes from the branch `main` by itself.

## How it works

1. **An application owns only its own schemas.** Its tables and migrations live in its
   repository.
2. **Everything shared is here.** The server, roles, rights, extensions. One application is one
   file in `apps/`.
3. **An application does not read another one's tables.** To share data it opens a *showcase*: a
   separate schema with views and functions. The others see only that.

| What changes | Where to do it | What happens to the database |
|---|---|---|
| a table, a column, an index | in the application's repository, with a migration | keeps working, the migration runs on the live database |
| a new application, a schema, reading another showcase | here, in `apps/` | keeps working, no restart |
| memory, port, PostgreSQL settings | here, in `compose.yaml` or `.env` | restarts for a few seconds, the data stays |

## Why it is built this way

- **One server for all.** Less memory, one update, one place for backups, and the data of two
  applications can be put together in one query. The price: when the server restarts, everyone
  waits.
- **A showcase instead of access to tables.** As long as the showcase stays the same, its owner
  reworks the tables freely. What has to be agreed on is a few views, not the whole database.
- **Plain SQL instead of a separate tool.** Anyone who knows SQL can read an application's file,
  and it is run by `psql`, which is already in the PostgreSQL image.
- **`apply.sh` instead of init scripts.** The init scripts of the PostgreSQL image run only once,
  while the database is still empty. `apply.sh` can be run any number of times: it brings roles
  and rights to what the files describe and does not touch the tables.
- **The server fetches changes from GitHub itself.** So it does not have to be opened to the
  outside, and GitHub does not have to hold a key to it.
- **The data lives in a separate Docker volume.** `docker compose down`, even with `-v`, does not
  delete it.

## Run it on your machine

Needs Docker Engine 28 or newer with Compose ([why 28](#deploy-to-a-server)), and bash (on
Windows, Git Bash).

```sh
git clone https://github.com/<owner>/<repository>.git
cd <repository>
cp .env.example .env
```

Put the database name and the passwords into `.env`, then:

```sh
docker volume create shared-db-pgdata   # this is where the database will live
docker compose up -d --wait
./apply.sh
```

When all is well, `apply.sh` ends with the line `done: <database name>`. The database is at:

- `127.0.0.1:5432` for programs on this machine;
- `db:5432` for containers in the Docker network `apps-net`.

## Configure

The settings live in `.env`. That file never gets into git.

| Variable | What it means | Default |
|---|---|---|
| `DATABASE_NAME` | the name of the database: lower-case letters, digits, `_`; chosen once, before the first start | required |
| `POSTGRES_PASSWORD` | the password of the administrator `postgres`; set before the first start, a later change here has no effect on the database | required |
| `ARCHIVER_PASSWORD` | the password of the application `chat-archiver`; every application has its own `…_PASSWORD` variable | required while the application's file is there |
| `VIEWER_PASSWORD` | turns on the login `viewer` for a person: sees every table, can change nothing | off |
| `DATABASE_PORT` | the port on `127.0.0.1`, when 5432 is taken | `5432` |
| `TEST_DATABASE_NAME` | a database for tests that may be wiped; created by `./apply.sh --test`, on a development machine only | none |
| `DEPLOY_INTERVAL_MINUTES` | how often the server looks for a new commit, in minutes | `5` |

A password is letters and digits only; `openssl rand -hex 24` makes a good one. After changing the
password of an application or of `viewer`, run `./apply.sh`. After changing the port, run
`docker compose up -d --wait`.

The settings of PostgreSQL itself are in `compose.yaml`, each with the reason for its value. The
container is given 1 GB of memory. The major version of PostgreSQL cannot be changed with a simple
edit: the data has to be moved to the new one.

## Connect an application

1. Copy `apps/chat-archiver.sql` to `apps/<application>.sql` and replace the role, the password
   variable and the schema names, both in the header and in the SQL.
2. Add the password variable to `.env`, and its name without a value to `.env.example`.
3. Run `./apply.sh`.
4. In the application's compose project, join the network `apps-net` (`external: true`) and
   connect to `db:5432` with the new role.

From then on the application creates its tables itself, with its own migrations. The one thing
they cannot do is `create schema`, not even with `if not exists`: schemas are created by this
repository.

To read another application's showcase, put its name into the line `-- reads:` at the top of your
file, and your own repository into the line `-- repository:`. The first gives the right to read;
the second is needed for you to be told that the showcase is changing.

`chat-archiver` is the first application connected and also the sample. Once you have a file of
your own, this one can be deleted together with the variable `ARCHIVER_PASSWORD`.

More about [applications](docs/applications.md) and the [showcase](docs/showcase.md).

## Deploy to a server

Needs Linux with systemd (the commands below are for Ubuntu), git, and Docker Engine 28 or newer
with Compose. In older versions of Docker a port opened only on `127.0.0.1` may be reachable from
neighbouring machines in the same network.

**The server runs everything that reaches `main` as root.** So make your own copy of this
repository and deploy that one, not this one. Give the right to push to its `main` to nobody you
would not trust with the server itself.

Run the commands as root. They are for a public copy; a private one also needs a
[key to read it](docs/server.md#a-private-copy-of-the-repository).

```sh
git clone https://github.com/<you>/<your copy>.git /opt/shared-db
cd /opt/shared-db
cp .env.example .env
chmod 600 .env
```

Put the database name and the passwords into `.env`, then:

```sh
docker volume create shared-db-pgdata
deploy/deploy.sh             # the first deployment
deploy/deploy.sh --install   # from here on the server updates itself
```

From now on the server checks `main` every 5 minutes and, when there is a new commit, applies it.
It does not delete volumes, does not change `.env` and does not touch the applications' tables.

| To | Command in `/opt/shared-db` |
|---|---|
| see what is deployed and whether it worked | `deploy/deploy.sh --status` |
| deploy now | `systemctl start shared-db-deploy` |
| try again after a failure | `deploy/deploy.sh --retry` |
| read the log | `journalctl -u shared-db-deploy -n 50` |

More about [the server](docs/server.md).

## Look at the data from your own computer

The port of the database is open only on the server itself, so you go in through an SSH tunnel:

```sh
ssh -L 5433:127.0.0.1:5432 <user>@<server>
```

While the tunnel is open, the database is at `127.0.0.1:5433` on your computer. Here `5432` is the
port on the server; if you changed `DATABASE_PORT`, put that one. In DBeaver the **SSH** tab does
the same. To look at the data it is better to log in as `viewer`, which `VIEWER_PASSWORD` turns
on.

## Limits

- **There are no backups.** They have to be set up separately, for example with `pg_dump`.
- **Nobody is told about a failed deployment.** The result can be seen only on the server.
- **There is one server.** When it is down, the database is down for every application.
- **The notice about a changing showcase has not been proven in use yet.** The GitHub workflow is
  written, but it has not had a real run.

## What is where

| Path | What is there |
|---|---|
| `compose.yaml` | the server: container, network, volume, PostgreSQL settings |
| `.env.example` | a sample of the settings, without values |
| `platform/` | the shared rules: default access closed, and the login `viewer` |
| `apps/` | one file per application |
| `apply.sh` | applies `platform/` and `apps/` to the database |
| `deploy/deploy.sh` | keeps a server on the latest commit of `main` |
| `consumers.sh` | shows who reads an application's showcase |
| `lib/` | shared by `apply.sh` and `consumers.sh` |
| `.github/workflows/` | tells the readers of a showcase that it is changing |
| `docs/` | the details: applications, showcase, server |
