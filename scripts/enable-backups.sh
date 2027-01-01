#!/usr/bin/env bash
# Runs on the photo server, as root, in this order (set-up-backups.sh does it for you):
#   enable-backups.sh key                  make the SSH key and print its public half
#   enable-backups.sh connect <address>    remember the backup machine; its host key comes on stdin
#   enable-backups.sh password             make the backup password, if there is none
#   enable-backups.sh start                first backup, then every night
set -euo pipefail
umask 077
key=/root/.ssh/backup_ed25519; hosts=/root/.ssh/backupbox_known_hosts; config=/root/.ssh/config
pass=/root/.restic-pass
export RESTIC_REPOSITORY="sftp:backupbox:/immich" RESTIC_PASSWORD_FILE=$pass RESTIC_CACHE_DIR=/var/cache/restic
die() { echo "STOPPED: $*" >&2; exit 1; }
reach() { echo 'ls /immich' | sftp -q -b - backupbox >/dev/null; }
[ "$(id -u)" = 0 ] || die "run this with sudo."

case "${1:-}" in
  key)
    install -d -m 700 /root/.ssh
    [ -s "$key" ] || ssh-keygen -q -t ed25519 -N "" -C photo-backup -f "$key"
    cat "$key.pub" ;;
  connect)
    address=${2:?the address of the backup machine is missing}
    read -r host_key
    [[ "$host_key" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+$ ]] || die "the host key on stdin is not an ed25519 key."
    echo "backupbox $host_key" > "$hosts"
    if [ -f "$config" ] && grep -q '^Host backupbox$' "$config"; then
      grep -qxF "    HostName $address" "$config" || die "$config knows another backupbox. Correct it by hand."
    else
      cat >> "$config" <<CONF
Host backupbox
    HostName $address
    User photobackup
    IdentityFile $key
    IdentitiesOnly yes
    HostKeyAlias backupbox
    UserKnownHostsFile $hosts
    StrictHostKeyChecking yes
    ConnectTimeout 15
    ServerAliveInterval 30
    ServerAliveCountMax 10
CONF
    fi
    reach || die "the backup machine does not let this server in."
    echo "The backup machine answers." ;;
  password)
    [ -s "$pass" ] || openssl rand -base64 32 > "$pass"
    echo "The backup password is in $pass." ;;
  start)
    [ -s "$pass" ] || die "there is no backup password yet."
    reach || die "the backup machine does not let this server in."
    restic cat config >/dev/null 2>&1 || restic init
    echo "The first backup is running..."
    if ! systemctl start immich-backup.service; then
      journalctl -u immich-backup.service -n 25 --no-pager
      die "the first backup failed. The nightly backup was not switched on."
    fi
    systemctl enable --now immich-backup.timer
    restic snapshots --tag nightly --compact
    # sed reads to the end. head would stop early, and pipefail would take that for a failure.
    systemctl list-timers immich-backup.timer --no-pager | sed -n 1,2p ;;
  *) die "say one of: key, connect, password, start." ;;
esac
