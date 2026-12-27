#!/usr/bin/env bash
# Lists the applications that read the showcase of <application>, from the headers of apps/*.sql.
# Needs neither Docker nor a database.
#
#   ./consumers.sh <application>
#
# One line per consumer: its name, a tab, its repository ("-" when its file declares none).
set -euo pipefail

cd "$(dirname "$0")"
. ./lib/headers.sh

die() {
  echo "consumers.sh: $*" >&2
  exit 1
}

[ "$#" -eq 1 ] || die "usage: ./consumers.sh <application>"
producer="$1"
valid_app_name "$producer" || die "'$producer' is not an application name"
[ -f "apps/$producer.sql" ] || die "apps/$producer.sql does not exist"

for file in apps/*.sql; do
  header_declared "$file" reads ||
    die "$file: the header needs exactly one '-- reads: <value>' line ('-' for none)"
  for read in $(header "$file" reads | tr ',' ' '); do
    [ "$read" = "$producer" ] || continue
    repository="$(header "$file" repository)"
    printf '%s\t%s\n' "$(basename "$file" .sql)" "${repository:--}"
  done
done
