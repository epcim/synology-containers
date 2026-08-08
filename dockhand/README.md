# Dockhand Stack Configuration

This directory contains the configuration for deploying **Dockhand** directly via Synology ContainerManager.

> [!WARNING]
> **Orchestration Workflow Notice (Deploy First, Secure Second)**:
> You **must** complete the entire first-time setup—including bootstrapping Dockhand, configuring git credentials, adding repositories, and performing your initial stack deployments—**before enabling any authentication** (either Traefik Basic Auth or Dockhand's native authentication).
> 
> If you enable authentication too early, the automated `just dockhand <recipe>` CLI scripts (which interact directly with the Dockhand API to register and sync stacks) will fail with `401 Unauthorized` because they are not yet configured to pass authentication credentials.
>
> **Recommended Order**:
> 1. Deploy Traefik & Dockhand.
> 2. Run your `just dockhand bootstrap <repo>` and complete initial stack deploys.
> 3. Once everything is working and verified, enable authentication to lock down the dashboards.

## Volume Layout

This stack is configured to use **three distinct Docker named volumes** to cleanly isolate database storage, git stacks, and configuration data without hitting permission or UID/GID conflicts on the Synology host:

* **`dockhand-data`** (mapped to `/data`): Persists configuration and the critical `.encryption_key` file.
* **`dockhand-db`** (mapped to `/data/db`): Persists the internal SQLite/Drizzle database.
* **`dockhand-git-repos`** (mapped to `/data/git-repos`): Persists the locally cloned Git repositories.

---

## The Critical Encryption Key (`.encryption_key`)

On first launch, Dockhand automatically generates a 32-byte cryptographic key and writes it to `/data/.encryption_key`.

> [!WARNING]
> This key is used to encrypt and decrypt sensitive database fields at rest (such as your private git keys, SSH credentials, and registry passwords). 
> **If this key is lost, your database becomes unreadable and you will be locked out of your configurations permanently!**

### Backup & Preservation

Always ensure that the `dockhand-data` named volume is backed up. The key file inside is:
`/var/lib/docker/volumes/dockhand-data/_data/.encryption_key` (on standard Docker setups)
`/volume1/@docker/volumes/dockhand_dockhand-data/_data/.encryption_key` (on Synology DSM)

---

## Migration Runbook (Bind Mounts ➔ Named Volumes)

If you are migrating an existing Dockhand installation that previously used the host bind-mount (`${DOCKER_DATA}/dockhand/data:/data`), your database (`dockhand-db`) and git repos (`dockhand-git-repos`) named volumes will load automatically. 

However, you **must** manually migrate the `.encryption_key` file from the host filesystem into the new `dockhand-data` named volume so Dockhand can decrypt your existing database.

Follow these step-by-step commands over SSH:

### 1. Stop the Stack
```bash
cd /volume1/docker/dockhand
docker compose stop
```

### 2. Copy the Encryption Key
Copy the single `.encryption_key` file from your legacy host path into the newly created named volume (run as `root` using `sudo`):
```bash
sudo cp -a /volume1/docker/dockhand/data/.encryption_key /volume1/@docker/volumes/dockhand_dockhand-data/_data/
```
*(Note: If your Docker project folder name is different, the prefix `dockhand_` on the volume folder may vary; verify with `docker volume ls` or `ls /volume1/@docker/volumes/`)*.

### 3. Start the Stack
```bash
docker compose start
```

### 4. Verify
Open the Dockhand UI and check that your stacks, repositories, and credentials are restored and fully accessible.
