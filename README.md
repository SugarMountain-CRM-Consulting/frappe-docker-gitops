# Frappe Docker GitOps

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Shell scripts for managing the full lifecycle of a [Frappe](https://frappeframework.com) / ERPNext Docker deployment — from first-time setup through upgrades, backups, and restores.

Designed to sit beside a cloned [frappe_docker](https://github.com/frappe/frappe_docker) repo so you can pull upstream updates independently without touching your own config. Your environment-specific files (`*.env`, `*.yaml`, `apps.json`, `backups/`) are git-ignored and never committed.

Each deployment is identified by an **instance name** (e.g. `erpnext`, `staging`). All scripts accept it as the first argument and default to `erpnext` when omitted — making it easy to manage multiple environments from the same repo.

## Folder structure

```
parent/
├── frappe_docker/         ← upstream repo (cloned by initialize.sh)
└── gitops/                ← this repo
    ├── apps.json              custom app list (git-ignored)
    ├── apps.json.example      template with erpnext + payments
    ├── <instance>.env         environment config (git-ignored)
    ├── <instance>.yaml        generated compose file (git-ignored)
    ├── backups/               backup files from backup.sh (git-ignored)
    ├── initialize.sh
    ├── regenerate.sh
    ├── build.sh
    ├── build-for-remote.sh
    ├── push-to-server.sh
    ├── up.sh
    ├── down.sh
    ├── new-site.sh
    ├── install-app.sh
    ├── fix-db-hosts.sh
    ├── show-config.sh
    ├── bench.sh
    ├── db.sh
    ├── upgrade.sh
    ├── migrate.sh
    ├── sync-assets.sh
    ├── scheduler-switch.sh
    ├── backup.sh
    ├── restore.sh
    ├── lint.sh
    └── LICENSE
```

## Prerequisites

- Docker with the Compose plugin (`docker compose version`)
- `git`
- `openssl` (for password generation)

## Quick start

```bash
git clone https://github.com/your-org/frappe-docker-gitops gitops
cd gitops

./initialize.sh           # guided setup — prompts for instance name, domains, image tag, etc.
                          # writes <instance>.env, pauses for review, then generates <instance>.yaml

# edit apps.json if you need custom apps

./build.sh                # build the custom Docker image
./up.sh                   # start all services
```

To manage multiple environments use the instance argument:

```bash
./initialize.sh staging
./build.sh staging
./up.sh staging
```

## Script reference

| Script | Usage | What it does |
|---|---|---|
| `initialize.sh` | `./initialize.sh [instance]` | First-time setup: clone frappe_docker, prompt for config, write env file (with review pause), generate compose file |
| `regenerate.sh` | `./regenerate.sh [instance]` | Regenerate the compose yaml from an existing env file (use after manually editing `<instance>.env`) |
| `build.sh` | `./build.sh [instance] [--fast] [--memory=<limit>]` | Build the custom ERPNext image using `apps.json`. Defaults to a full `--no-cache` rebuild. Pass `--fast` to only bust the `bench init` layer and reuse cached OS/dependency layers — useful when iterating on `apps.json` without a `Containerfile` change. The build runs with a memory ceiling via `docker buildx build --memory` (default: `4G`) to protect other running services from OOM events; override with `--memory=6G` etc. |
| `build-for-remote.sh` | `./build-for-remote.sh [instance] [--fast] [--memory=<limit>]` | Fetch `apps.json` and the image tag from the remote server, build locally, and stream the image back over SSH. Requires `SSH_TARGET` in `<instance>.env`. See [Building locally for a remote server](#building-locally-for-a-remote-server). |
| `push-to-server.sh` | `./push-to-server.sh <instance> <ssh-target>` | Stream a locally built image to a remote Docker host over SSH. No temp file or registry needed — the image is piped directly into `docker load` on the server. |
| `up.sh` | `./up.sh [instance]` | Start all services (`docker compose up -d`) |
| `down.sh` | `./down.sh [instance] [-v]` | Stop all services; `-v` also removes volumes (full teardown) |
| `new-site.sh` | `./new-site.sh [instance]` | Create sites from `NGINX_PROXY_HOSTS`, with interactive per-site app selection |
| `install-app.sh` | `./install-app.sh <instance> <site> <app> [app...]` | Install one or more apps on an existing site |
| `fix-db-hosts.sh` | `./fix-db-hosts.sh [instance]` | Fix MariaDB user hosts after container restarts cause DB connection failures |
| `show-config.sh` | `./show-config.sh [instance]` | Print common_site_config.json and each site's site_config.json |
| `bench.sh` | `./bench.sh [instance]` | Open an interactive shell in the backend container at the bench directory |
| `db.sh` | `./db.sh [instance]` | Open an interactive MariaDB root shell |
| `upgrade.sh` | `./upgrade.sh [instance]` | Pull frappe_docker updates, prompt for new tag, rebuild image, recreate containers, sync asset hashes, run migrations |
| `migrate.sh` | `./migrate.sh [instance]` | Run `bench migrate` on all sites |
| `sync-assets.sh` | `./sync-assets.sh [instance]` | Resync `assets.json` with the hashed files in the running image (see [Asset hash mismatch](#asset-hash-mismatch)) |
| `scheduler-switch.sh` | `./scheduler-switch.sh <instance> <on\|off> [site...]` | Enable or disable the Frappe scheduler for all sites (or specific ones). Restarts the scheduler container afterward. |
| `backup.sh` | `./backup.sh [instance]` | Full backup (DB + files) for all sites, saved to `backups/<timestamp>/` |
| `restore.sh` | `./restore.sh <instance> <site> <backup-file>` | Restore a site from a host-side backup file |
| `lint.sh` | `./lint.sh` | Syntax-check all scripts and smoke-test `initialize.sh` |

## initialize.sh prompts

| Prompt | Default | Notes |
|---|---|---|
| Instance name | `erpnext` | Used for project name and file names (`<instance>.env`, `<instance>.yaml`) |
| ERPNext version | `v16.14.0` | `v` prefix required |
| Custom image name | `localhost/<instance>` | e.g. `localhost/myimage` or `registry.example.com/myimage` |
| Image tag | `16.0.0` | Semantic version |
| DB root password | auto-generated | `openssl rand` 24-char password |
| Domain(s) | `erp.example.com` | Comma-separated, no spaces — e.g. `erp.example.com,crm.example.com` |
| HTTP publish port | `80` | |

After the env file is written, the script **pauses** so you can review and edit it (e.g. `CLIENT_MAX_BODY_SIZE`, `PROXY_READ_TIMEOUT`, `FRAPPE_SITE_NAME_HEADER`) before the compose file is generated.

The script shows which compose overrides are applied by default and lists all available overrides from `frappe_docker/overrides/` so you can regenerate the compose file with a different combination if needed.

## Creating sites

After the stack is up, create sites for all domains in `NGINX_PROXY_HOSTS`:

```bash
./new-site.sh               # or ./new-site.sh staging
```

The script prompts once for an admin password, then for each site:
- Skips creation if the site already exists
- Lists available apps from the bench and lets you choose which to install (comma-separated names, `all`, or blank to skip)

To install additional apps on an existing site later:

```bash
./install-app.sh erpnext mysite.example.com erpnext hrms
```

## MariaDB connection failures after restart

Frappe binds each site's database user to the container's IP at creation time. When containers restart, Docker may reassign IPs, causing authentication failures. `new-site.sh` fixes this automatically after creating sites. For existing installations, run:

```bash
./fix-db-hosts.sh               # or ./fix-db-hosts.sh staging
```

This updates all site DB users to allow connections from any host (`%`), which is safe since MariaDB is not exposed outside the Docker network.

## Scheduled jobs

Frappe's `scheduler` container runs `bench schedule`, which enqueues due jobs into Redis for the workers to execute. Jobs defined in `hooks.py` (under `scheduler_events`) are synced to the `Scheduled Job Type` doctype when an app is installed.

The scheduler must be explicitly enabled per site. After creating a site and installing apps, run:

```bash
./scheduler-switch.sh ckm on          # all sites from NGINX_PROXY_HOSTS
./scheduler-switch.sh ckm on mysite.example.com   # specific site only
```

To verify jobs are firing, open `/desk#List/Scheduled Job Type/List` in the browser — the **Last Execution** column should update within a minute or two. You can also disable the scheduler temporarily (e.g. during maintenance):

```bash
./scheduler-switch.sh ckm off
```

## Upgrading

```bash
./upgrade.sh              # or ./upgrade.sh staging
```

Prompts for the new image tag. Handles everything: pulling frappe_docker updates, rebuilding the image, regenerating the compose config, restarting containers, syncing asset hashes, and running migrations.

If you are iterating quickly on `apps.json` and the `Containerfile` itself has not changed, you can skip the full layer rebuild with `--fast`:

```bash
./build.sh erpnext --fast
```

## Building on a production server

The `build.sh` script runs `docker buildx build --memory` to cap memory usage during the build. This limits each build step to the configured ceiling so that an OOM event during the build only kills the build process and never affects other running containers, databases, or services on the same VM.

The default ceiling is `4G`. Adjust it to fit your server's available headroom:

```bash
./build.sh ckm --memory=6G
```

If your server has no swap space, consider adding a swapfile as an additional safety net. Swap does not replace the memory limit but prevents a hard crash if the limit is set too tight:

```bash
fallocate -l 4G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
```

## Building locally for a remote server

If your production server doesn't have enough free RAM to build the image without disrupting running services, you can build on your local machine and stream the result directly to the server over SSH — no Docker registry or temp file needed.

The server is treated as the **source of truth** for `apps.json` and the image tag: `build-for-remote.sh` pulls both from the server before building, so the local machine always produces exactly the image the server expects.

### Setup

Add two entries to your local `<instance>.env`:

```
SSH_TARGET=user@your-server.example.com
REMOTE_GITOPS_PATH=~/frappe-docker-gitops   # optional — this is the default
REMOTE_INSTANCE=ckm                         # optional — defaults to local instance name
```

`REMOTE_GITOPS_PATH` is the path to this repo on the server. `REMOTE_INSTANCE` only needs to be set if the instance name on the server differs from the local one.

### Workflow

```bash
# On your local machine — does everything in one command:
./build-for-remote.sh ckm

# Then on the server:
./up.sh ckm
./migrate.sh ckm
```

`build-for-remote.sh` runs these steps:

1. Fetches `apps.json` from the server and writes it locally
2. Reads `CUSTOM_TAG` from the server's `<instance>.env` and syncs it locally if it differs
3. Calls `build.sh` (all build logic stays there — `--fast` and `--memory` flags are forwarded)
4. Calls `push-to-server.sh` to pipe the image over SSH into `docker load` on the server

If you just want to push an already-built image without re-fetching config, use `push-to-server.sh` directly:

```bash
./push-to-server.sh ckm user@your-server.example.com
```

## Asset hash mismatch

After deploying a rebuilt image you may see CSS/JS assets fail to load in the browser (404s). This happens because the persistent `sites/` Docker volume retains the old `assets.json` (which maps bundle names to content-hashed filenames), while the new image contains freshly compiled files with different hashes. The `upgrade.sh` script handles this automatically, but if you deploy manually (e.g. `build.sh` → `down.sh` → `up.sh`) you may need to run it yourself:

```bash
./sync-assets.sh              # or ./sync-assets.sh staging
```

This runs `bench build --using-cached` inside the backend container — it rescans the compiled dist files and rewrites `assets.json` to match in a few seconds, without recompiling anything.

## Backup & restore

```bash
./backup.sh               # backs up all sites
./backup.sh staging       # backs up a specific instance
```

Backup files are automatically copied from the container to `gitops/backups/<timestamp>/` on the host and removed from the container. Three files are created per site: `*-database.sql.gz`, `*-files.tar`, `*-private-files.tar`.

To restore, point the script at the database file on the host — companion files in the same folder are included automatically:

```bash
./restore.sh erpnext mysite.example.com ./backups/20240101_120000/20240101_sitename-database.sql.gz
```

## Custom apps

Edit `apps.json` before running `build.sh`. See `apps.json.example` for the format. The file is passed as a Docker build secret so credentials in URLs are not stored in image layers.

## Security

- `*.env`, `*.yaml`, `apps.json`, and `backups/` are all git-ignored — no passwords or tokens are ever committed
- DB passwords are auto-generated with `openssl rand` by default
- Build secrets (`apps.json`) are passed via `--secret` and never baked into image layers

## Further reading

- [frappe_docker documentation](https://github.com/frappe/frappe_docker/tree/main/docs)
- [Environment variables reference](https://github.com/frappe/frappe_docker/blob/main/docs/02-setup/04-env-variables.md)
- [Single server setup guide](https://github.com/frappe/frappe_docker/blob/main/docs/02-setup/08-single-server-nginxproxy-example.md)

## License

MIT — see [LICENSE](LICENSE).
