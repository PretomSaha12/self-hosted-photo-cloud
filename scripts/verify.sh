#!/usr/bin/env bash
# Read-only health and security check for the photo server.
# Prints one line per check: PASS|FAIL|SKIP  <name>  <detail>
# Exits 1 if any check FAILs. Makes no changes to the system.
# Set PHOTO_HOST to the name of your server.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMMICH_DIR="${IMMICH_DIR:-$HOME/immich-app}"
PHOTO_HOST="${PHOTO_HOST:-photo-server}"
fails=0

report() { # status name detail
  printf '%s  %s  %s\n' "$1" "$2" "$3"
  if [ "$1" = "FAIL" ]; then fails=$((fails + 1)); fi
}

# --- host -------------------------------------------------------------------
h="$(hostname 2>/dev/null || true)"
if [ "$h" = "$PHOTO_HOST" ]; then report PASS hostname "$h"; else report FAIL hostname "got '$h', want '$PHOTO_HOST'"; fi

tz="$(timedatectl 2>/dev/null | grep "Time zone" | sed 's/^ *//' || true)"
if [ -n "$tz" ]; then report PASS timezone "$tz"; else report FAIL timezone "no 'Time zone' line from timedatectl"; fi

uu="$(systemctl is-enabled unattended-upgrades 2>/dev/null || true)"
if [ "$uu" = "enabled" ]; then report PASS unattended-upgrades "$uu"; else report FAIL unattended-upgrades "is-enabled: '${uu:-unknown}'"; fi

# --- network ----------------------------------------------------------------
ufw_out="$(sudo ufw status verbose 2>/dev/null || true)"
if ! grep -q "Status: active" <<<"$ufw_out"; then
  report FAIL ufw "not active"
elif ! grep -q "deny (incoming)" <<<"$ufw_out"; then
  report FAIL ufw "active but default incoming is not deny"
elif ! grep -Eq '^22(/tcp)?[[:space:]]' <<<"$ufw_out"; then
  report FAIL ufw "active, deny incoming, but no port-22 rule"
else
  report PASS ufw "active, default deny incoming, $(grep -Ec '^22(/tcp)?[[:space:]]' <<<"$ufw_out") port-22 rule(s)"
fi

if grep -q ':22 ' <<<"$(ss -tlnp 2>/dev/null || true)"; then report PASS sshd-listening ":22"; else report FAIL sshd-listening "nothing on :22"; fi

sshd_vals="$(sudo sshd -T 2>/dev/null | grep -Ei 'passwordauthentication|permitrootlogin' | tr '\n' ' ' || true)"
if [ ! -f /etc/ssh/sshd_config.d/10-hardening.conf ]; then
  report SKIP sshd-hardening "hardening skipped (no 10-hardening.conf installed); current: ${sshd_vals:-unknown}"
elif grep -qi 'passwordauthentication no' <<<"$sshd_vals" && grep -qi 'permitrootlogin no' <<<"$sshd_vals"; then
  report PASS sshd-hardening "$sshd_vals"
else
  report FAIL sshd-hardening "10-hardening.conf present but effective: ${sshd_vals:-unknown}"
fi

# --- docker + immich --------------------------------------------------------
if sudo docker compose version >/dev/null 2>&1; then
  report PASS docker "$(sudo docker compose version 2>/dev/null | head -n1)"
else
  report FAIL docker "'docker compose version' failed"
fi

if [ -f "$IMMICH_DIR/docker-compose.yml" ]; then
  ps_out="$(cd "$IMMICH_DIR" && sudo docker compose ps 2>/dev/null || true)"
  rows="$(tail -n +2 <<<"$ps_out" | grep -v '^[[:space:]]*$' || true)"
  n="$(grep -c . <<<"$rows" || true)"
  bad="$(grep -Ev '[[:space:]]Up[[:space:]]' <<<"$rows" | awk '{print $1}' | tr '\n' ' ' || true)"
  unhealthy="$(grep -E 'unhealthy|Restarting' <<<"$rows" | awk '{print $1}' | tr '\n' ' ' || true)"
  # Plain `docker compose ps` lists only running
  # containers, so a stopped container is not shown here. Compare the count below with
  # the number of services in docker-compose.yml if in doubt.
  if [ "${n:-0}" -eq 0 ]; then
    report FAIL immich-containers "no running containers in $IMMICH_DIR"
  elif [ -n "${bad// /}" ] || [ -n "${unhealthy// /}" ]; then
    report FAIL immich-containers "not up/healthy: ${bad}${unhealthy}"
  else
    report PASS immich-containers "$n container(s) up"
  fi
else
  report FAIL immich-containers "$IMMICH_DIR/docker-compose.yml not found"
fi

ping_out="$(curl -fsS http://127.0.0.1:2283/api/server/ping 2>/dev/null || true)"
if grep -q '"res":"pong"' <<<"$ping_out"; then report PASS immich-ping "$ping_out"; else report FAIL immich-ping "got '${ping_out:-no response}'"; fi

if [ -f "$IMMICH_DIR/.env" ]; then
  mode="$(stat -c %a "$IMMICH_DIR/.env")"
  if [ "$mode" = "600" ]; then report PASS env-mode "600"; else report FAIL env-mode "mode $mode, want 600"; fi
else
  report FAIL env-mode "$IMMICH_DIR/.env not found"
fi

tracked="$(git -C "$ROOT" ls-files | grep -E '(^|/)\.env$' || true)"
if [ -z "$tracked" ]; then report PASS env-not-in-git "no .env tracked in repo"; else report FAIL env-not-in-git "tracked: $tracked"; fi

# --- tailscale --------------------------------------------------------------
if command -v tailscale >/dev/null 2>&1; then
  tsv="$(tailscale version 2>/dev/null | head -n1 || true)"
  tsa="$(systemctl is-active tailscaled 2>/dev/null || true)"
  if [ "$tsa" != "active" ]; then
    report FAIL tailscale "installed ($tsv) but tailscaled is '${tsa:-unknown}'"
  elif tailscale status >/dev/null 2>&1; then
    report PASS tailscale "$tsv, signed in"
  else
    report SKIP tailscale "installed ($tsv), tailscaled active, not signed in"
  fi
else
  report FAIL tailscale "not installed"
fi

# --- backups ----------------------------------------------------------------
if command -v restic >/dev/null 2>&1; then
  report PASS restic "$(restic version 2>/dev/null | head -n1)"
else
  report FAIL restic "not installed"
fi

missing=""
for f in /usr/local/sbin/immich-backup.sh /etc/systemd/system/immich-backup.service /etc/systemd/system/immich-backup.timer; do
  [ -f "$f" ] || missing="$missing $f"
done
if [ -z "$missing" ]; then report PASS backup-files "script and units installed"; else report FAIL backup-files "missing:$missing"; fi

if [ -f /etc/systemd/system/immich-backup.timer ]; then
  ts="$(systemctl is-enabled immich-backup.timer 2>/dev/null || true)"
  if [ "$ts" = "enabled" ]; then
    report PASS backup-timer "enabled"
  else
    report SKIP backup-timer "is-enabled: ${ts:-unknown} (run scripts/enable-backups.sh)"
  fi
else
  report SKIP backup-timer "timer unit not installed"
fi

# --- power and disk ---------------------------------------------------------
st="$(systemctl is-enabled sleep.target 2>/dev/null || true)"
if [ "$st" = "masked" ]; then report PASS sleep-masked "$st"; else report FAIL sleep-masked "sleep.target is '${st:-unknown}'"; fi

use="$(df -h / | awk 'NR==2 {gsub("%","",$5); print $5}')"
if [ -n "$use" ] && [ "$use" -le 85 ]; then
  report PASS disk-free "$((100 - use))% free on /"
else
  report FAIL disk-free "${use:-?}% used on / (need at least 15% free)"
fi

if [ "$fails" -gt 0 ]; then
  echo "verify: $fails check(s) FAILED"
  exit 1
fi
echo "verify: no check failed (a SKIP is a step that is not finished yet)"
