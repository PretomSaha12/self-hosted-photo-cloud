# Self-hosted photo cloud

A private replacement for Google Photos: [Immich](https://immich.app) in Docker on an Ubuntu virtual machine, behind a firewall that is closed by default.

**Status (January 2027): running.** SSH takes keys only, Immich is reachable over HTTPS from my own devices only, and an encrypted backup to a second machine is scheduled for every night. The restore test covers the whole library of about 9 GB: all 4,693 files came back identical, and the database loaded into an empty one. The library has 1,375 items. The 4,693 files also include Live Photo clips, burst frames, previews and the database copy.

```mermaid
flowchart LR
  phone["Phone and laptop"] -- "Tailscale, HTTPS" --> immich
  subgraph server["Ubuntu virtual machine, firewall closed by default"]
    immich["Immich"] --> db[("PostgreSQL")]
    immich --> cache[("Valkey")]
    immich --> ml["machine learning:<br/>faces and search"]
  end
  immich -- "nightly, encrypted (restic over SFTP)" --> box["Second Linux machine:<br/>account that can only store files"]
```

## What it shows

| Skill | How | State |
|---|---|---|
| Containers | Immich, PostgreSQL, Valkey and machine learning with Docker Compose; the password file is readable by its owner only | done |
| Linux administration | automatic security updates, [log rotation](host/docker-daemon.json), sleep disabled | done |
| Network security | UFW denies incoming traffic by default; see the [firewall notes](docs/firewall.md) for its gap | done |
| Verification | one read-only script with 17 checks, [verify.sh](scripts/verify.sh) | all 17 pass |
| Private access | HTTPS inside the private network, one access rule for one port, [script](scripts/enable-tailscale.sh) | done: every other port is blocked |
| SSH with keys only | no passwords, no root login, [settings](host/sshd-10-hardening.conf) | done: a password and root are refused |
| Backups | encrypted; 7 daily, 4 weekly and 12 monthly copies; 5% is read back each night, [script](backup/immich-backup.sh); [restore test](scripts/test-restore.sh) for files and database | done: on a separate encrypted drive; a failed backup is tried again, at most three times; the restore test of every file passed |

## The problem worth reading about

**Docker walks past the firewall.** UFW said that only the local network could reach port 2283. The server said otherwise: Docker writes its own rules for a published port, and they are evaluated before UFW's. The firewall looked right and did nothing.

The repair is to stop publishing the port at all: Immich listens on 127.0.0.1, and Tailscale Serve is the only way in. It is live, and the edit is tested in CI. The evidence and the repair are in [docs/firewall.md](docs/firewall.md).

## Check the server

```console
$ PHOTO_HOST=my-server bash scripts/verify.sh
PASS  ufw  active, default deny incoming, 1 port-22 rule(s)
PASS  immich-ping  {"res":"pong"}
PASS  env-mode  600
SKIP  backup-timer  is-enabled: disabled (run scripts/enable-backups.sh)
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
6. Backups, from a Mac, with a second Linux machine to hold them: run [scripts/set-up-backups.sh](scripts/set-up-backups.sh). It makes an [account that can only store files](scripts/prepare-backup-box.sh) on that machine, [connects the photo server](scripts/enable-backups.sh), makes the first backup and [tests a restore](scripts/test-restore.sh). If the backup machine gets a separate encrypted drive later, [this script](scripts/move-backups-to-drive.sh) moves the backups onto it, compares every file and has the drive unlock at every start. Keep the backup password in a password manager: without it, nobody can open the backups.
7. Run `scripts/verify.sh`.

## How it was built

I set the goal and the limits. AI coding agents ran the installation from written runbooks. One agent built, a second one checked each phase against its log, and a phase counted as done only when the log proved it.

The agents were not allowed to run a disk command, reboot, sign in anywhere, or touch a setting that could lock me out. Those steps were left for me. I added the SSH key myself, and passwords were switched off only after a login with the key had worked. I also signed the server in to the private network and added its access rule. The old port was closed only after the new address had answered. I ran the backup setup and keep its password.

## Not finished

- A full restore onto an empty machine. So far a restore into an empty folder and an empty database is tested.
- A copy outside the house.
- An alert when a nightly backup fails.
