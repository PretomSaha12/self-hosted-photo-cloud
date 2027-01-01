#!/usr/bin/env bash
# Runs on your Mac. Connects the photo server to the backup machine, makes the first backup and
# tests a restore. Safe to run again. It asks for your password on the backup machine.
#   PHOTO=admin@photo-server BOX=me@backup-machine bash scripts/set-up-backups.sh [--system-disk]
# FROM is the photo server's address as the backup machine sees it (default: its Tailscale address).
set -euo pipefail
: "${PHOTO:?for example admin@photo-server}" "${BOX:?for example me@backup-machine}"
address=${BOX#*@}; known=${KNOWN_HOSTS:-$HOME/.ssh/known_hosts}; storage=${1:-}
here=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "STOPPED: $*" >&2; exit 1; }
opts=(-o ConnectTimeout=8 -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$known")
# shellcheck disable=SC2029  # the commands are put together here on purpose
photo() { ssh "${opts[@]}" "$PHOTO" "$@"; }
# shellcheck disable=SC2029
box() { ssh "${opts[@]}" "$BOX" "$@"; }
enable() { photo "sudo bash .photo-backup-setup/scripts/enable-backups.sh $*"; }

echo "1. Can everything be reached?"
[ -z "$storage" ] || [ "$storage" = --system-disk ] || die "$storage is not known here."
photo true </dev/null || die "the photo server does not answer."
box true </dev/null || die "the backup machine does not answer."
[ -n "$storage" ] || box mountpoint -q /srv/data </dev/null || die "no drive is mounted at /srv/data on the backup machine. Mount one there, or add --system-disk."
photo "timeout 6 bash -c '</dev/tcp/$address/22'" </dev/null 2>/dev/null || die "the photo server cannot reach port 22 of the backup machine. Is the network rule saved?"
from=${FROM:-$(photo tailscale ip -4 </dev/null)}
host_key=$(ssh-keygen -F "$address" -f "$known" | awk '!/^#/ && $2 == "ssh-ed25519" && !n++ {print $2, $3}')
[ -n "$host_key" ] || die "this Mac does not know the backup machine's host key. Sign in to it once first."

echo "2. The files for the photo server"
photo 'mkdir -p -m 700 .photo-backup-setup' </dev/null
tar --no-xattrs --no-mac-metadata -C "$here" -cf - scripts/enable-backups.sh scripts/test-restore.sh backup | photo 'tar -C .photo-backup-setup -xf -'
photo 'cd .photo-backup-setup && sudo install -m 700 backup/immich-backup.sh /usr/local/sbin/immich-backup.sh &&
  sudo install -m 644 backup/immich-backup.service backup/immich-backup.timer /etc/systemd/system/ && sudo systemctl daemon-reload' </dev/null
public=$(enable key </dev/null)

echo "3. The storage account on the backup machine (it asks for your password there)"
folder=$(box mktemp -d </dev/null)
box "cat > $folder/prepare.sh" < "$here/scripts/prepare-backup-box.sh"
box "cat > $folder/key.pub" <<<"$public"
ssh -t "${opts[@]}" "$BOX" "sudo bash $folder/prepare.sh $folder/key.pub $from $storage; r=\$?; rm $folder/prepare.sh $folder/key.pub; rmdir $folder; exit \$r"

echo "4. The connection"
enable connect "$address" <<<"$host_key"

echo "5. The backup password"
enable password </dev/null
photo sudo cat /root/.restic-pass </dev/null | tr -d '\n' | pbcopy
echo "It is on your clipboard now. Save it in your password manager: without it nobody can open the backups."
read -r -p "Press Enter once it is saved. The clipboard is then emptied. "
pbcopy </dev/null

echo "6. The first backup"
enable start </dev/null
echo "7. The restore test"
photo sudo bash .photo-backup-setup/scripts/test-restore.sh </dev/null
