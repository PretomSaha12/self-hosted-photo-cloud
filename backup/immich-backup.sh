#!/usr/bin/env bash
# Every night: a fresh copy of the database, then that copy and the photos go to the backup
# machine, encrypted. Installed as /usr/local/sbin/immich-backup.sh and run by systemd.
set -euo pipefail
umask 077
export RESTIC_REPOSITORY="sftp:backupbox:/immich"
export RESTIC_PASSWORD_FILE="/root/.restic-pass"
export RESTIC_CACHE_DIR="/var/cache/restic"

# The photos alone are half a backup: albums, people and accounts live in the database.
dumps=/var/backups/immich
install -d -m 700 "$dumps"
# shellcheck disable=SC2016  # the variables belong to the container's shell
docker exec immich_postgres sh -c 'pg_dump --clean --if-exists --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' |
  gzip --rsyncable > "$dumps/immich-db.sql.gz.part"
if ! grep -q 'PostgreSQL database dump complete' <<<"$(gunzip -c "$dumps/immich-db.sql.gz.part" | tail -n 10)"; then
  echo "The database copy is not complete. Nothing was backed up." >&2
  exit 1
fi
mv "$dumps/immich-db.sql.gz.part" "$dumps/immich-db.sql.gz"

restic unlock   # removes only locks left by a run that was cut off
restic backup /srv/immich/library "$dumps" --tag nightly
restic forget --tag nightly --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --prune
restic check --read-data-subset=5%
