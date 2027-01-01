#!/usr/bin/env bash
# Runs on the backup machine, as root. Moves the backups from the system disk to an encrypted
# data drive that is already formatted and open as /dev/mapper/data, and has the machine unlock
# and mount that drive by itself at every start. It erases nothing: the old copy stays.
#   sudo bash move-backups-to-drive.sh
set -euo pipefail
name=data; mapper=/dev/mapper/$name; place=/srv/data; old=/srv/data.on-system-disk; temp=/mnt/new-data
key=/etc/cryptsetup-keys.d/$name.key
die() { echo "STOPPED: $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "run this with sudo."
[ -b "$mapper" ] || die "$mapper is not there. Open the encrypted drive first."
[ "$(blkid -s TYPE -o value "$mapper")" = ext4 ] || die "$mapper has no ext4 file system."
part=/dev/$(lsblk -srno NAME,TYPE "$mapper" | awk '$2 == "part" && !n++ {print $1}')
[ "$(blkid -s TYPE -o value "$part")" = crypto_LUKS ] || die "$part is not an encrypted partition."
[ -z "$(findmnt -rno TARGET "$mapper" || true)" ] || die "$mapper is mounted already."
mountpoint -q "$place" && die "a drive is mounted at $place already."
[ -d "$place/backups/immich" ] || die "there are no backups in $place."
[ ! -e "$old" ] || die "$old exists already."
! grep -qE "^${name}[[:space:]]" /etc/crypttab || die "/etc/crypttab has a line for $name already."
! grep -qE "[[:space:]]${place}[[:space:]]" /etc/fstab || die "/etc/fstab has a line for $place already."
if pgrep -u photobackup >/dev/null; then die "a backup is running. Try again in a few minutes."; fi

echo "1. Copy and compare"
install -d -m 700 "$temp"
mount -o nodev,nosuid,noexec "$mapper" "$temp"
trap 'if mountpoint -q "$temp"; then umount "$temp"; fi' EXIT
chown root:root "$temp"; chmod 755 "$temp"
cp -a "$place/." "$temp/"
sync
diff -r "$place" "$temp" -x lost+found || die "the copy is not identical. Nothing was switched."
owners() { (cd "$1" && find . -name lost+found -prune -o -printf '%p %u:%g %m\n' | sort); }
[ "$(owners "$place")" = "$(owners "$temp")" ] || die "owners or permissions differ. Nothing was switched."
echo "   $(find "$temp/backups" -type f | wc -l) files, all identical"

echo "2. Unlock the drive at every start (it asks for the drive's passphrase)"
install -d -m 700 "$(dirname "$key")"
[ -s "$key" ] || (umask 077; head -c 64 /dev/urandom > "$key")
if ! cryptsetup open --test-passphrase --key-file "$key" "$part" 2>/dev/null; then
  cryptsetup luksAddKey --pbkdf-memory 262144 "$part" "$key"
fi
cryptsetup open --test-passphrase --key-file "$key" "$part" || die "the key file does not open the drive."

echo "3. Switch over"
umount "$temp"
cp -p /etc/fstab /etc/fstab.before-data-drive
[ ! -e /etc/crypttab ] || cp -p /etc/crypttab /etc/crypttab.before-data-drive
mv "$place" "$old"
install -d -m 755 "$place"
echo "$name UUID=$(blkid -s UUID -o value "$part") $key luks,nofail" >> /etc/crypttab
echo "$mapper $place ext4 defaults,nodev,nosuid,noexec,nofail 0 2" >> /etc/fstab
systemctl daemon-reload
if ! mount "$place" || [ ! -d "$place/backups/immich" ]; then
  if mountpoint -q "$place"; then umount "$place"; fi
  cp -p /etc/fstab.before-data-drive /etc/fstab
  if [ -e /etc/crypttab.before-data-drive ]; then cp -p /etc/crypttab.before-data-drive /etc/crypttab; fi
  rmdir "$place"; mv "$old" "$place"; systemctl daemon-reload
  die "the new drive did not mount. Everything is back as it was."
fi
echo "Done. The backups are on the data drive now:"
df -h "$place"
echo "The copy on the system disk is still in $old."
