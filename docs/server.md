# The server

What is behind the steps of [Deploy to a server](../README.md#deploy-to-a-server). All commands are
for root, in the folder of the checkout, `/opt/shared-db`.

Before the first step check the versions with `docker --version`, `docker compose version` and
`git --version`: Docker Engine 28 or newer, Compose as the command `docker compose` (not
`docker-compose`), git 2.

## A private copy of the repository

The server reads a private copy with a key of its own that can do nothing else. Make the key:

```sh
mkdir -p -m 700 /root/.ssh
ssh-keygen -t ed25519 -N '' -C deploy -f /root/.ssh/platform_deploy
cat /root/.ssh/platform_deploy.pub
```

Add the printed line on GitHub: your copy, *Settings*, *Deploy keys*, *Add deploy key*. Leave
*Allow write access* off.

Trust GitHub's host key, and compare the fingerprint this prints with the
[ones GitHub publishes](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints):

```sh
ssh-keyscan -t ed25519 github.com >> /root/.ssh/known_hosts
ssh-keygen -lf /root/.ssh/known_hosts
```

Then clone with that key instead of the `git clone` in the README, and keep using it:

```sh
GIT_SSH_COMMAND='ssh -i /root/.ssh/platform_deploy -o IdentitiesOnly=yes' \
  git clone git@github.com:<you>/<your copy>.git /opt/shared-db
cd /opt/shared-db
git config core.sshCommand 'ssh -i /root/.ssh/platform_deploy -o IdentitiesOnly=yes'
```

## What a deployment does

The server fetches the repository itself: nothing connects to it from outside, and no secret of the
server is kept on GitHub.

- It runs `docker compose up -d --wait` and `./apply.sh`. When `compose.yaml` did not change, the
  container is left alone. When it did, the container is recreated on the same volume and the
  database is unavailable for a few seconds.
- It never stops the server, never removes a volume, never edits `.env`, and has nothing to do with
  application tables: those are created by each application's own migrations.
- **A deployment that fails** is recorded, and the timer does not try the same commit again; the
  database stays as it was before the failing file. Fix it with a new commit, which is a new
  attempt, or with `deploy/deploy.sh --retry`.
- **Files changed by hand on the server** stop the deployment: it never overwrites them.
- **A new application** needs its password in the server's `.env` before the commit that adds its
  file is pushed; otherwise that deployment fails, saying the password is missing.

How often it looks for a new commit is `DEPLOY_INTERVAL_MINUTES` in `.env`; after changing it run
`deploy/deploy.sh --install`. When it looks next: `systemctl list-timers shared-db-deploy.timer`.

## Where the data lives

In the Docker volume `shared-db-pgdata`. It does not belong to the compose project, so
`docker compose down`, even with `-v`, keeps it, and so does recreating the container. Only
`docker volume rm shared-db-pgdata` deletes the database.

The folder `dumps/` is reserved for backups and is ignored by git.

## The login `viewer`

To look at the data without being able to change it, set `VIEWER_PASSWORD` in `.env` and run
`./apply.sh`. That gives a login `viewer` which:

- reads every table and view of every application, also the ones created later;
- cannot insert, update, delete, create or drop anything: it has no privilege to write;
- cannot call an application's functions, as long as the application's file takes `execute` away
  from `public` the way `apps/chat-archiver.sql` does.

Remove the variable and apply again, and the login is closed and its sessions are ended.

It reads application tables directly, not only showcases: it is for a person, never for an
application. A table with row-level security needs a policy of its own for this role.

## A desktop client

The port is open on the server's `127.0.0.1` only, so a client goes through an SSH tunnel. In
DBeaver:

- **Main**: host `127.0.0.1`, port `5432`, the database name, a role and its password from the
  server's `.env`.
- **SSH**: *Use SSH Tunnel*, the server's address, and the same user and key (or password) as in a
  terminal.

If the connection fails with `invalid value for parameter "TimeZone": "Europe/Kiev"`, the client
sends the old name of the time zone and the server accepts only the new one. In DBeaver set
*Preferences*, *User Interface*, *Client timezone* to `Europe/Kyiv`.

## Settings of PostgreSQL

The container is limited to 1024 MB. The settings that follow from that limit are on the command
line in `compose.yaml`, each with the reason for its value. The time zone, `Europe/Kyiv`, is there
too, in three places; put your own.

The image tag pins both the PostgreSQL major version and the Debian release. Another major version
cannot read the data of this one, and another Debian release sorts text differently under the
existing indexes. Changing either is a planned procedure, not a `docker compose pull`.
