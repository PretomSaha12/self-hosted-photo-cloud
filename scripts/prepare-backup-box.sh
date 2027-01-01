#!/usr/bin/env bash
# Runs on the backup machine, as root. Makes an account that can store files in one folder
# and do nothing else: no password, no shell, no forwarding, no view of the other files.
#   sudo bash prepare-backup-box.sh <file with the public key> <address of the photo server> [--system-disk]
#   sudo bash prepare-backup-box.sh --undo        (the stored backups stay)
# The backups go to a data drive mounted at /srv/data, or with --system-disk to the system disk.
set -euo pipefail
user=photobackup; root=/srv/data/backups
conf=/etc/ssh/sshd_config.d/60-photobackup.conf; keys=/etc/ssh/photobackup_keys
die() { echo "STOPPED: $*" >&2; exit 1; }
reload() { if systemctl is-active -q ssh; then systemctl reload ssh; fi; }

[ "$(id -u)" = 0 ] || die "run this with sudo."
if [ "${1:-}" = --undo ]; then
  rm -f "$conf" "$keys"; reload
  if getent passwd "$user" >/dev/null; then userdel "$user"; fi
  echo "The account is gone. The backups are still in $root."
  exit 0
fi
[ $# -ge 2 ] || die "two things are needed: the public key file and the photo server's address."
public=$(cat "$1"); from=$2
[[ "$public" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+(\ [A-Za-z0-9@._-]+)?$ ]] || die "$1 is not one ed25519 public key."
[[ "$from" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "$from is not an IPv4 address."
if [ "${3:-}" != --system-disk ]; then
  mountpoint -q /srv/data || die "no drive is mounted at /srv/data. Mount one there, or add --system-disk."
fi
install -d -m 755 /run/sshd
allowed=$(sshd -T -C "user=$user,host=photos,addr=$from" | awk '$1 == "allowusers" {print $2}')
if [ -n "$allowed" ] && ! grep -qxF "$user" <<<"$allowed"; then
  die "only these accounts may sign in here: $(tr '\n' ' ' <<<"$allowed"). Add $user to AllowUsers, then run this again."
fi

getent passwd "$user" >/dev/null || useradd --system --user-group --no-create-home --home-dir / --shell /usr/sbin/nologin "$user"
# sshd accepts a locked-in folder only if root owns it and everything above it.
install -d -o root -g root -m 755 /srv/data "$root"
install -d -o "$user" -g "$user" -m 700 "$root/immich"
# Root owns the key file, so the account cannot give itself more rights.
echo "restrict,from=\"$from\" $public" > "$keys"; chmod 644 "$keys"
cat > "$conf" <<CONF
Match User $user
    AuthorizedKeysFile $keys
    AuthenticationMethods publickey
    ChrootDirectory $root
    ForceCommand internal-sftp
    AllowTcpForwarding no
    X11Forwarding no
CONF
chmod 644 "$conf"
if ! sshd -t; then rm -f "$conf" "$keys"; die "sshd refused the new settings. They were removed again."; fi
reload
echo "The account $user is ready. It can write to $root/immich only."
