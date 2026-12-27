#!/usr/bin/env bash
# Brings roles, grants and extensions in line with platform/*.sql and apps/*.sql.
# Run it after "docker compose up -d --wait" and again after every change; a run without
# changes alters nothing.
#
#   ./apply.sh          the shared database (DATABASE_NAME in .env)
#   ./apply.sh --test   the throw-away test database (TEST_DATABASE_NAME in .env); created if missing
set -euo pipefail

cd "$(dirname "$0")"

# Git Bash on Windows rewrites arguments and variables that look like paths. Nothing here is one.
export MSYS_NO_PATHCONV=1
export MSYS2_ENV_CONV_EXCL='*'

# The comment that marks a database as created by --test. Only a marked database is ever treated
# as disposable.
readonly marker='disposable: created by apply.sh --test'

die() {
  echo "apply.sh: $*" >&2
  exit 1
}

mode=main
case "${1:-}" in
  "") ;;
  --test) mode=test ;;
  *) die "unknown argument '$1' (usage: ./apply.sh [--test])" ;;
esac
[ "$#" -le 1 ] || die "too many arguments (usage: ./apply.sh [--test])"

[ -f .env ] || die ".env not found: copy .env.example to .env and fill it in"

# Read .env as plain KEY=VALUE lines. It is never executed as a script.
database_name=
test_database_name=
password_args=()
line_number=0
while IFS= read -r line || [ -n "$line" ]; do
  line_number=$((line_number + 1))
  line="${line%$'\r'}"
  case "$line" in
    "" | \#*) continue ;;
  esac
  [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || die ".env line $line_number is not KEY=VALUE"
  key="${BASH_REMATCH[1]}"
  value="${BASH_REMATCH[2]}"
  if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then
    value="${BASH_REMATCH[1]}"
  fi
  case "$key" in
    DATABASE_NAME) database_name="$value" ;;
    TEST_DATABASE_NAME) test_database_name="$value" ;;
    POSTGRES_PASSWORD) ;;
    *_PASSWORD)
      # Handed to psql by name; the value never appears on a command line.
      if [ -n "$value" ]; then
        export "$key=$value"
        password_args+=(-e "$key")
      fi
      ;;
  esac
done < .env

valid_name() {
  [[ "$1" =~ ^[a-z_][a-z0-9_]*$ ]]
}

[ -n "$database_name" ] || die "DATABASE_NAME is not set in .env"
valid_name "$database_name" || die "DATABASE_NAME may hold only lower-case letters, digits and '_'"

# Who reads whose showcase is declared in the headers of apps/*.sql ("-- reads: <application>").
# The grants are generated from those lines here and applied after every file, so the order of
# the files does not matter and a header cannot say one thing while the database does another.
readonly reader_mark='showcase reader, managed by apply.sh'

. ./lib/headers.sh

shopt -s nullglob
app_files=(apps/*.sql)

showcases=" "
for file in ${app_files[@]+"${app_files[@]}"}; do
  app="$(basename "$file" .sql)"
  valid_app_name "$app" ||
    die "$file: the file name may hold only lower-case letters, digits, '-' and '_'"
  for key in role showcase reads; do
    header_declared "$file" "$key" ||
      die "$file: the header needs exactly one '-- $key: <value>' line ('-' for none)"
  done
  role="$(header "$file" role)"
  valid_name "$role" || die "$file: the header needs '-- role: <role name>'"
  showcase="$(header "$file" showcase)"
  if [ -n "$showcase" ]; then
    valid_name "$showcase" || die "$file: showcase '$showcase' is not a schema name"
    case "$showcases" in
      *" $showcase "*) die "$file: showcase '$showcase' is already declared by another file" ;;
    esac
    showcases="$showcases$showcase "
  fi
  for read in $(header "$file" reads | tr ',' ' '); do
    [ "$read" != "$app" ] || die "$file: an application cannot read itself"
    valid_app_name "$read" || die "$file: reads '$read', which is not an application name"
    [ -f "apps/$read.sql" ] || die "$file: reads '$read', but apps/$read.sql does not exist"
    [ -n "$(header "apps/$read.sql" showcase)" ] ||
      die "$file: reads '$read', but apps/$read.sql declares no showcase"
  done
done

reads_sql=
declared_readers=
for producer in ${app_files[@]+"${app_files[@]}"}; do
  showcase="$(header "$producer" showcase)"
  [ -n "$showcase" ] || continue
  reader="${showcase}_reader"
  declared_readers="$declared_readers'$reader',"
  members=
  reads_sql+="comment on role \"$reader\" is '$reader_mark';"$'\n'
  for consumer in "${app_files[@]}"; do
    for read in $(header "$consumer" reads | tr ',' ' '); do
      [ "$read" = "$(basename "$producer" .sql)" ] || continue
      role="$(header "$consumer" role)"
      members="$members'$role',"
      reads_sql+="grant \"$reader\" to \"$role\";"$'\n'
    done
  done
  # Whoever is a member without a declaration loses the membership.
  reads_sql+="select distinct format('revoke %I from %I', '$reader', m.rolname)
from pg_auth_members a join pg_roles m on m.oid = a.member
where a.roleid = '$reader'::regrole and m.rolname <> all (array[${members%,}]::text[]) \\gexec"$'\n'
done
# A reader role whose showcase is no longer declared by any file keeps no members.
reads_sql+="select distinct format('revoke %I from %I', r.rolname, m.rolname)
from pg_roles r
join pg_auth_members a on a.roleid = r.oid
join pg_roles m on m.oid = a.member
where shobj_description(r.oid, 'pg_authid') = '$reader_mark'
  and r.rolname <> all (array[${declared_readers%,}]::text[]) \\gexec"$'\n'

psql_as_superuser() {
  # Notices ("already exists, skipping") are silenced: on a repeated run they are the normal case.
  docker compose exec -T -e PGOPTIONS=--client-min-messages=warning \
    ${password_args[@]+"${password_args[@]}"} db \
    psql -X -q -v ON_ERROR_STOP=1 -U postgres "$@"
}

docker compose exec -T db pg_isready -q -h 127.0.0.1 -U postgres -d "$database_name" ||
  die "the server is not ready: run 'docker compose up -d --wait' first"

if [ "$mode" = test ]; then
  [ -n "$test_database_name" ] || die "--test needs TEST_DATABASE_NAME in .env"
  valid_name "$test_database_name" ||
    die "TEST_DATABASE_NAME may hold only lower-case letters, digits and '_'"
  [ "$test_database_name" != "$database_name" ] ||
    die "TEST_DATABASE_NAME must differ from DATABASE_NAME"
  case "$test_database_name" in
    postgres | template0 | template1) die "TEST_DATABASE_NAME cannot be '$test_database_name'" ;;
  esac

  # Empty when the database does not exist; otherwise "exists:" followed by its comment.
  state="$(psql_as_superuser -d postgres -At -v name="$test_database_name" <<'SQL'
select 'exists:' || coalesce(shobj_description(oid, 'pg_database'), '')
from pg_database where datname = :'name';
SQL
  )"
  if [ -z "$state" ]; then
    echo "creating test database $test_database_name"
    psql_as_superuser -d postgres -c "create database \"$test_database_name\""
    psql_as_superuser -d postgres -c "comment on database \"$test_database_name\" is '$marker'"
  elif [ "$state" != "exists:$marker" ]; then
    die "database '$test_database_name' exists and is not marked as created by --test; refusing to treat it as disposable. If it is a leftover of an interrupted --test run, drop it and run again"
  fi
  database="$test_database_name"
  disposable=on
else
  database="$database_name"
  disposable=off
fi

files=(platform/*.sql apps/*.sql)
[ "${#files[@]}" -gt 0 ] || die "no SQL files found in platform/ and apps/"

for file in "${files[@]}"; do
  echo "$database <- $file"
  # One transaction per file: a file applies completely or not at all.
  psql_as_superuser -d "$database" -v disposable="$disposable" --single-transaction -f - < "$file" ||
    die "$file failed on database '$database'; nothing from this file was applied"
done

echo "$database <- reads declared in apps/*.sql"
psql_as_superuser -d "$database" --single-transaction -f - <<< "$reads_sql" ||
  die "granting the declared reads failed on database '$database'"

echo "done: $database"
