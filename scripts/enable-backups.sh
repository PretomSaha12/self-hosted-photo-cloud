#!/usr/bin/env bash
# Run AFTER the backup box has its own user, root on this server has an SSH key for it,
# and root's ~/.ssh/config has a host alias named "backupbox".
set -euo pipefail
sudo ssh -o BatchMode=yes backupbox 'echo ok' || { echo "Cannot reach backupbox as root over SSH. Set up the SSH key and the alias first."; exit 1; }
if ! sudo test -s /root/.restic-pass; then
  sudo sh -c 'umask 077; openssl rand -base64 32 > /root/.restic-pass'
  echo "SAVE THIS PASSWORD IN YOUR PASSWORD MANAGER NOW (without it the backups cannot be opened):"
  sudo cat /root/.restic-pass
  read -r -p "Press Enter once it is saved. "
fi
R="sftp:backupbox:/srv/backups/immich"
sudo restic -r "$R" --password-file /root/.restic-pass snapshots >/dev/null 2>&1 || sudo restic -r "$R" --password-file /root/.restic-pass init
sudo systemctl enable --now immich-backup.timer
sudo systemctl start --no-block immich-backup.service
systemctl list-timers immich-backup.timer
echo "First backup is running. Watch: journalctl -fu immich-backup.service"
