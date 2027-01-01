# Self-hosted photo cloud

A private replacement for Google Photos on an Ubuntu virtual machine: [Immich](https://immich.app) in Docker, reachable only over a private network, with encrypted backups to a second machine every night.

```mermaid
flowchart LR
  phone["Phone and laptop"] -- "Tailscale (WireGuard), HTTPS" --> serve
  subgraph server["Ubuntu server, firewall closed by default"]
    serve["Tailscale Serve :443"] --> immich["Immich on 127.0.0.1:2283"]
    immich --> db[("PostgreSQL")]
    immich --> cache[("Valkey")]
    immich --> ml["machine learning:<br/>faces and search"]
  end
  immich -- "nightly, restic over SFTP, encrypted" --> box["Backup machine"]
```

## What it shows

| Skill | How | Where |
|---|---|---|
| Linux administration | systemd service and timer, automatic security updates, log rotation, sleep disabled | [backup/](backup/), [host/](host/) |
| Network security | UFW denies incoming traffic by default; no port is forwarded on the router; HTTPS only inside the private network | [firewall notes](docs/firewall.md) |
| Access | SSH with keys only, no root login | [sshd settings](host/sshd-10-hardening.conf) |
| Backups | encrypted and deduplicated; 7 daily, 4 weekly and 12 monthly copies; 5% of the data is read back and checked each night | [backup script](backup/immich-backup.sh) |
| Verification | one read-only script with 17 checks | [verify.sh](scripts/verify.sh) |

## The problem worth reading about

**Docker walks past the firewall.** UFW said that only the local network could reach port 2283. The server said otherwise: Docker writes its own rules for a published port, and they are evaluated before UFW's. The firewall looked right and did nothing.

The repair was to stop publishing the port at all. Immich now listens on 127.0.0.1, and Tailscale Serve is the only way in. The evidence and the fix are in [docs/firewall.md](docs/firewall.md).

## Check the server

```console
$ PHOTO_HOST=my-server bash scripts/verify.sh
PASS  ufw  active, default deny incoming, 1 port-22 rule(s)
PASS  immich-ping  {"res":"pong"}
PASS  env-mode  600
...
```

It prints PASS, FAIL or SKIP for each check, changes nothing, and exits with 1 if anything fails. A SKIP is a step that is not finished yet, such as a backup timer that was never switched on.

## Set it up

1. Install Docker from its own package source, then fetch the official Compose file:
   ```sh
   mkdir -p ~/immich-app && cd ~/immich-app
   curl -fsSLO https://github.com/immich-app/immich/releases/latest/download/docker-compose.yml
   ```
2. Copy [immich/.env.example](immich/.env.example) to `~/immich-app/.env`, set a database password, run `chmod 600 .env` and start it with `sudo docker compose up -d`.
3. Firewall, in this order, so that you do not lock yourself out:
   ```sh
   sudo ufw default deny incoming
   sudo ufw allow from <your subnet> to any port 22 proto tcp
   sudo ufw allow in on tailscale0
   sudo ufw enable
   ```
4. Test a login with your SSH key in a second terminal. Only then copy `host/sshd-10-hardening.conf` to `/etc/ssh/sshd_config.d/10-hardening.conf` and reload SSH.
5. Run `sudo tailscale up`, then [scripts/enable-tailscale.sh](scripts/enable-tailscale.sh). It serves Immich over HTTPS on the private network and takes the port off every other address.
6. Install the files in [backup/](backup/), then run [scripts/enable-backups.sh](scripts/enable-backups.sh). Keep the password it shows in a password manager: without it, nobody can open the backups.
7. Run `scripts/verify.sh`.

## How it was built

I set the goal and the limits, and did every step that needed my own hands: sign-ins, keys, the network change and switching on the backups. AI coding agents ran the installation from written runbooks. One agent built, a second one checked each phase against its log, and a phase counted as done only when the log proved it.

The agents were not allowed to run a disk command, reboot, sign in anywhere, or touch the setting that could lock me out.

## Not finished

- A restore onto an empty machine, timed and written down. A backup is only proven by a restore.
- An alert when a nightly backup fails. Today the failure is only in the system log.
