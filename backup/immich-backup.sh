#!/usr/bin/env bash
set -euo pipefail
export RESTIC_REPOSITORY="sftp:backupbox:/srv/backups/immich"
export RESTIC_PASSWORD_FILE="/root/.restic-pass"

restic backup /srv/immich/library --tag nightly
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --prune
restic check --read-data-subset=5%
