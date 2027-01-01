#!/usr/bin/env bash
# Runs on the photo server, as root. Restores the newest backup into an empty folder, compares
# every file with the live one, and loads the database copy into a throwaway database.
# It changes nothing that is live, and removes what it made.
set -euo pipefail
umask 077
export RESTIC_REPOSITORY="sftp:backupbox:/immich" RESTIC_PASSWORD_FILE=/root/.restic-pass RESTIC_CACHE_DIR=/var/cache/restic
[ "$(id -u)" = 0 ] || { echo "Run this with sudo." >&2; exit 1; }
work=$(mktemp -d /var/tmp/restore-test.XXXXXX); box=restore-test-$$
trap 'docker rm -f "$box" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
started=$SECONDS

restic restore latest --tag nightly --target "$work/files" --quiet
same=0; changed=0; gone=0
while IFS= read -r -d '' file; do
  live=/${file#"$work/files/"}
  if [ ! -e "$live" ]; then gone=$((gone + 1))
  elif cmp -s "$file" "$live"; then same=$((same + 1))
  else changed=$((changed + 1)); echo "differs: $live"; fi
done < <(find "$work/files" -type f -print0)
echo "files restored: $((same + changed + gone)), identical to the live ones: $same, different: $changed, no longer live: $gone"

image=$(docker inspect -f '{{.Config.Image}}' immich_postgres)
docker run -d --name "$box" --network none --memory 1g --pull never \
  -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=only-for-this-test -e POSTGRES_DB=immich "$image" >/dev/null
ready=no
for _ in $(seq 1 40); do
  # The image starts the database twice; only the second one listens on TCP.
  if docker exec "$box" pg_isready -q -h 127.0.0.1 -U postgres -d immich; then ready=yes; break; fi
  sleep 1
done
[ "$ready" = yes ] || { echo "The throwaway database did not start."; exit 1; }
gunzip -c "$work/files/var/backups/immich/immich-db.sql.gz" |
  sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/" |
  docker exec -i "$box" psql -q -v ON_ERROR_STOP=1 --single-transaction -U postgres -d immich >/dev/null
count='select (select count(*) from "user") || $$ accounts, $$ || (select count(*) from asset) || $$ photos and videos$$'
# shellcheck disable=SC2016  # the variables belong to the container's shell
live=$(docker exec immich_postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "$1"' sh "$count")
restored=$(docker exec "$box" psql -U postgres -d immich -Atc "$count")
echo "database live:     $live"
echo "database restored: $restored"
if [ "$changed" = 0 ] && [ "$same" -gt 0 ] && [ "$live" = "$restored" ]; then
  echo "RESTORE TEST PASSED in $((SECONDS - started)) seconds"
else
  echo "RESTORE TEST FAILED: see the differences above"; exit 1
fi
