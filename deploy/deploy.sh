#!/usr/bin/env bash
# Keeps a server on the latest commit of the branch "main". Run by a systemd timer; see
# "Deploy to a server" in README.md.
#
#   deploy/deploy.sh            fetch; when there is something new, or the last deployment was
#                               interrupted: docker compose up -d --wait, ./apply.sh
#   deploy/deploy.sh --retry    deploy the current commit again, also after it failed
#   deploy/deploy.sh --status   what was deployed last, and how it ended
#   deploy/deploy.sh --install  write the systemd service and timer for this checkout and start
#                               the timer; run it again after changing DEPLOY_INTERVAL_MINUTES
#
# It never stops the server, never removes a volume and never edits .env.
#
# The whole script is one function, so that bash has read all of it before git replaces the file.
set -euo pipefail

main() {
  local branch=main
  local unit=shared-db-deploy
  local unit_dir=/etc/systemd/system
  local state_file=.deploy-state

  cd "$(dirname "$0")/.."
  local repository
  repository="$(pwd)"

  die() {
    echo "deploy.sh: $*" >&2
    exit 1
  }

  # How often the timer looks for a new commit: DEPLOY_INTERVAL_MINUTES in .env, 5 when absent.
  interval_minutes() {
    local value=
    if [ -f .env ]; then
      value="$(awk -F= '$1 == "DEPLOY_INTERVAL_MINUTES" { gsub(/[ \t\r"'"'"']/, "", $2); print $2 }' .env | tail -n 1)"
    fi
    value="${value:-5}"
    [[ "$value" =~ ^[1-9][0-9]{0,3}$ ]] ||
      die "DEPLOY_INTERVAL_MINUTES in .env must be a whole number of minutes, 1 to 9999"
    echo "$value"
  }

  service_unit() {
    cat <<UNIT
[Unit]
Description=Deploy the shared database from its repository
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
WorkingDirectory=$repository
ExecStart=$repository/deploy/deploy.sh
Environment=HOME=/root
TimeoutStartSec=15min
UNIT
  }

  timer_unit() {
    cat <<UNIT
[Unit]
Description=Look for a new commit of the shared database every $1 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=$1min

[Install]
WantedBy=timers.target
UNIT
  }

  # Writes the units when they differ from what this checkout and .env describe.
  # Prints "changed" when something was written.
  write_units() {
    local minutes changed=
    minutes="$(interval_minutes)"
    if [ "$(service_unit)" != "$(cat "$unit_dir/$unit.service" 2> /dev/null || true)" ]; then
      service_unit > "$unit_dir/$unit.service"
      changed=yes
    fi
    if [ "$(timer_unit "$minutes")" != "$(cat "$unit_dir/$unit.timer" 2> /dev/null || true)" ]; then
      timer_unit "$minutes" > "$unit_dir/$unit.timer"
      changed=yes
    fi
    [ -z "$changed" ] || echo changed
  }

  record() {  # record <deployed|failed|started> <commit>
    printf '%s %s %s\n' "$1" "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$state_file"
  }

  # What is deployed must be exactly a commit of the branch: nothing edited by hand.
  check_checkout() {
    [ "$(git rev-parse --abbrev-ref HEAD)" = "$branch" ] ||
      die "the checkout is not on the branch '$branch'"
    [ -z "$(git status --porcelain --untracked-files=no)" ] ||
      die "tracked files were changed on this machine; refusing to deploy them"
  }

  apply_commit() {
    local commit
    check_checkout
    commit="$(git rev-parse HEAD)"
    echo "deploying $commit"
    record started "$commit"
    if docker compose up -d --wait && ./apply.sh; then
      # On a server where the timer is installed, keep it in step with the repository and .env.
      if [ -f "$unit_dir/$unit.timer" ] && [ "$(write_units)" = changed ]; then
        systemctl daemon-reload
        systemctl restart "$unit.timer"
        echo "systemd units updated"
      fi
      record deployed "$commit"
      echo "deployed $commit"
    else
      record failed "$commit"
      die "deployment of $commit FAILED; fix it with a new commit, or run deploy/deploy.sh --retry"
    fi
  }

  local mode="${1:-}"
  [ "$#" -le 1 ] || die "too many arguments"

  if [ "$mode" = --status ]; then
    echo "checkout:  $(git rev-parse HEAD)"
    echo "last run:  $(cat "$state_file" 2> /dev/null || echo 'nothing recorded yet')"
    exit 0
  fi

  # One deployment at a time, whoever started it. The re-exec below inherits the open lock, and
  # is told so: opening the lock file a second time would let go of it for a moment.
  if [ "${DEPLOY_LOCK_HELD:-}" != 1 ] && command -v flock > /dev/null; then
    exec 9> .deploy.lock
    flock -n 9 || die "another deployment is running"
    export DEPLOY_LOCK_HELD=1
  fi

  case "$mode" in
    --install)
      [ "$(id -u)" = 0 ] || die "--install must run as root"
      [ -d "$unit_dir" ] || die "$unit_dir not found: this machine does not use systemd"
      write_units > /dev/null
      systemctl daemon-reload
      systemctl enable "$unit.timer" > /dev/null
      systemctl restart "$unit.timer"
      echo "installed: $unit.timer runs $repository/deploy/deploy.sh every $(interval_minutes) minutes"
      ;;
    --retry | --apply)
      apply_commit
      ;;
    "")
      git fetch --quiet origin "$branch"
      local head target state_result= state_commit=
      head="$(git rev-parse HEAD)"
      target="$(git rev-parse FETCH_HEAD)"
      if [ -f "$state_file" ]; then
        read -r state_result state_commit _ < "$state_file" || true
      fi

      if [ "$target" != "$head" ]; then
        check_checkout
        # Only ever forwards. A commit made on this machine is never deployed.
        git merge-base --is-ancestor HEAD FETCH_HEAD ||
          die "the checkout has commits that are not on origin/$branch; refusing to deploy them"
        git merge --quiet --ff-only FETCH_HEAD
        # The new version of this script does the rest.
        exec "$repository/deploy/deploy.sh" --apply
      fi

      # Nothing new. Finished, well or badly, means done: the same commit is not tried twice.
      # Anything else - no record yet, or a deployment cut short - is deployed now.
      if [ "$state_commit" = "$head" ] && { [ "$state_result" = deployed ] || [ "$state_result" = failed ]; }; then
        exit 0
      fi
      apply_commit
      ;;
    *)
      die "unknown argument '$mode' (usage: deploy/deploy.sh [--retry | --status | --install])"
      ;;
  esac
}

main "$@"
