#!/usr/bin/env bash
# Run AFTER `sudo tailscale up` and enabling MagicDNS + HTTPS in the admin console.
set -euo pipefail
tailscale status >/dev/null || { echo "Tailscale is not signed in. Run: sudo tailscale up"; exit 1; }
sudo tailscale serve --bg --https=443 http://127.0.0.1:2283
tailscale serve status
cd ~/immich-app
if grep -q "127.0.0.1:2283:2283" docker-compose.yml; then
  echo "Immich is already bound to 127.0.0.1"
else
  cp docker-compose.yml "docker-compose.yml.bak.$(date +%s)"
  sed -i -E "s|^([[:space:]]*-[[:space:]]*)(['\"]?)2283:2283(['\"]?)|\1\2127.0.0.1:2283:2283\3|" docker-compose.yml
  grep -n "2283" docker-compose.yml
  grep -q "127.0.0.1:2283:2283" docker-compose.yml || { echo "Could not edit the port line; edit it by hand."; exit 1; }
  sudo docker compose up -d
fi
sleep 10
curl -fsS http://127.0.0.1:2283/api/server/ping && echo
echo "Done. Open the https:// address shown above."
