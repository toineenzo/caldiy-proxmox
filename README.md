# caldiy-proxmox

Proxmox VE helper script that creates a **native Debian 13 LXC** with [Cal.diy](https://github.com/calcom/cal.diy) — the MIT-licensed community edition of Cal.com — including **API v2**, PostgreSQL and Redis. No Docker.

It works like the scripts on [community-scripts.org](https://community-scripts.org): run one command in the Proxmox shell, pick default or advanced settings, done.

## Install

Run in the **Proxmox VE shell** (not inside a container):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/toineenzo/caldiy-proxmox/main/ct/caldiy.sh)"
```

Default resources: 2 cores, 3 GB RAM, 16 GB disk, unprivileged, DHCP.
**Advanced settings** also let you set the public URLs, e.g. `https://cal.example.com` and `https://cal-api.example.com/v2`. Leave them empty to use `http://<container-ip>:3000` and `http://<container-ip>:5555/v2`.

After installation, open the web app and create the first (admin) account.

## What gets installed

| Component | Details |
|---|---|
| Cal.diy web app | `caldiy-web.service`, port **3000** |
| Cal.diy API v2 | `caldiy-api.service`, port **5555** (`/v2/...`) |
| PostgreSQL 17 | database/user `caldiy` (random password) |
| Redis | localhost only, 128 MB max |
| Node.js | version matching the build (currently 22) |

Configuration lives in `/opt/caldiy/.env` (secrets are generated during install). After changing URLs or e-mail settings: `systemctl restart caldiy-web caldiy-api`.

## Update

Inside the container, run:

```bash
update
```

The update downloads the newest release, backs up the database to `/opt/caldiy/backups/`, keeps the previous version in `/opt/caldiy/app.old`, runs migrations and restarts the services.

## Migrating from Cal.com / another instance

```bash
caldiy-restore /path/to/dump.sql.gz   # plain pg_dump (--no-owner --no-privileges), optionally gzipped; --yes skips the prompt
```

Also copy `NEXTAUTH_SECRET` and `CALENDSO_ENCRYPTION_KEY` from the old instance into `/opt/caldiy/.env`, otherwise stored calendar/app credentials cannot be decrypted.

## How it works

Cal.diy has no prebuilt images or binaries, and building it needs ~8 GB RAM. The [release workflow](.github/workflows/release.yml) builds the web app and API v2 natively on GitHub Actions (weekly, only when upstream changed) and publishes the result as a release. The LXC only downloads and runs it. URLs are baked into Next.js builds, so the build contains placeholders that `caldiy-apply-urls` replaces with the values from `.env` on every start.

```
ct/caldiy.sh                 entry point (host) + update logic
misc/build.func              menus, storage/template selection, LXC creation
misc/install.func            helpers used inside the container
misc/bin/                    caldiy-apply-urls, caldiy-restore (installed into the LXC)
install/caldiy-install.sh    installation inside the container
.github/workflows/release.yml  native Cal.diy build → GitHub release
```

Prefer Docker? See [toineenzo/caldiy-docker](https://github.com/toineenzo/caldiy-docker).

## License

MIT for the scripts in this repository. Cal.diy itself is MIT-licensed by its authors. Inspired by [community-scripts/ProxmoxVE](https://github.com/community-scripts/ProxmoxVE).
