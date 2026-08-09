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

---

## 📖 User Tutorial: Managing Application Stacks (`_stacks/`)

Dockhand utilizes an elegant, automated GitOps and REST API integration to configure, sync, and deploy your applications. This tutorial covers configuring environment variables, secrets, and daily operations.

### 1. Application-Specific Environment Variables (`.env`) 📝

Each application stack is stored inside the `_stacks/` directory (e.g., `_stacks/docusaurus/`). 

To define environment variables for an application:
1. **Create/Edit the `.env` file** inside the specific stack's directory:
   👉 Path: `_stacks/<app-name>/.env` (Example: `_stacks/docusaurus/.env`)
2. **Define your variables** in standard `KEY=VALUE` format:
   ```env
   LOCAL_DOCS_PATH=/volume2/Firma/IT/dokumentace
   LOCAL_DOCS_PATH_2=/volume2/Firma/IT/dokumentace_2
   ```
3. **Deploy changes**: When you run `just d sync <app-name>`, the `just` recipe automatically parses your local `.env` file and uploads the variables directly into Dockhand's database on the Synology NAS.

> [!NOTE]
> Environment files (`.env`) inside `_stacks/` are ignored by Git. They are safely kept on your workstation and uploaded directly to Dockhand via its API.

---

### 2. Managing Secrets Securely 🔒

Secrets (like passwords or API keys) should **never** be written to plaintext `.env` files. You can set them securely in two ways:

#### Option A: Set individual secrets via CLI
```bash
just d set-secret <stack-name> <SECRET_KEY> "secret-value"
# Example:
just d set-secret docusaurus DOCKHAND_BASIC_AUTH_USERS "admin:$$2y$$..."
```

#### Option B: Load an entire secrets file
1. Create an unencrypted secrets file (e.g., `/tmp/secrets.env`) containing your secrets.
2. Load them directly via the recipe:
   ```bash
   just d load-secrets <stack-name> /path/to/secrets.env
   ```

---

### 3. Day-to-Day CLI Recipes ⚡

We have created native, public aliases to make managing your stacks simple and standard:

| Command | Action | Description |
| :--- | :--- | :--- |
| `just d list` | List Registered | Shows all git credentials, repositories, and active stacks. |
| `just d status` | Check Status | Lists all registered stacks and their current sync/deployment state. |
| `just d info <stack>` | Inspect Stack | Prints deep metadata, sync status, and commit details for a stack. |
| `just d deploy <stack>` | Deploy / Restart | Deploys (or restarts) a stack on the NAS. |
| `just d deploy-all` | Deploy All | Triggers deployment for all registered stacks simultaneously. |
| `just d sync-all` | Pull & Deploy All | Syncs latest templates from Git and redeploys everything. |
| `just d sync <stack> [force]` | Sync & Redeploy | Pulls latest Git templates, uploads `.env` variables, and redeploys the stack. Pass `"true"` to force-recreate. |

---

### 💡 Step-by-Step Example: Docusaurus Wiki

To add and display your Synology-stored IT documentation:

1. **Configure local path**: In `_stacks/docusaurus/.env`, add:
   ```env
   LOCAL_DOCS_PATH=/volume2/Firma/IT/dokumentace
   ```
2. **Deploy stack**: Run the sync-deploy recipe:
   ```bash
   just d sync docusaurus "true"
   ```
3. **Verify running**: Verify the container started on your NAS:
   ```bash
   docker ps | grep docusaurus
   ```
4. **Obsidian Integration**: Download [Obsidian](https://obsidian.md/), click *"Open folder as vault"*, choose `/volume2/Firma/IT/dokumentace`, and start editing markdown files in real-time!
5. **Load live edits**: Whenever you write or update markdown files inside Obsidian, simply restart the container to compile and push your changes live:
   ```bash
   docker restart docusaurus
   ```

