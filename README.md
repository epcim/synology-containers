# Synology ContainerManager Repository

Docker container configurations for Synology NAS (DSM 7.3+), supporting multi-environment deployments via clean Git Worktrees.

---

## 🚀 Workflow Philosophy

This repository manages only your **core routing and management infrastructure** (Traefik + Dockhand). All of your individual application stacks (Homepage, Joplin, Calibre, beets, etc.) live in a **completely separate Git repository** (the applications catalog) containing your generic Docker Compose configurations.

* **No Redundancy**: You **never** clone or download your applications repository (`_stacks/`) on the remote Synology NAS. 
* **Pure GitOps**: Dockhand pulls your application configurations directly from your remote Git server (GitHub or Forgejo) to execute them.
* **Workstation-Driven**: Your workstation `just` CLI is used strictly to register new apps and securely upload environment variables/secrets on the fly.
* **Unified Codebase**: Manage all your physical deployments (e.g., Home NAS and Lab NAS) from a single private repository using branch isolation and **Git Worktrees**.

---

## 🛠️ Quick Start Setup

### Phase 1: Core Infrastructure Setup (On Synology NAS)

To get started, you clone this core infrastructure repository onto your NAS and launch Traefik and Dockhand.

#### Mount the NAS Folder (Locally on Workstation)

Mount the remote NAS `/volume1/docker` folder directly onto your workstation. This allows you to work with the filesystem directly from your local IDE (e.g., VS Code, Cursor) and run local CLI tools like `just`:

#### On macOS:
```bash
# Create the mount point:
mkdir -p /Volumes/docker

# Mount the remote folder via SMB (replace with your NAS credentials and IP):
mount_smbfs - //username@192.168.1.100/docker/ /Volumes/docker
```
*(On macOS, you can also mount this in Finder by pressing `CMD + K` and typing `smb://192.168.1.100/docker`)*

#### On Linux:
```bash
# Install cifs-utils if needed:
sudo apt install cifs-utils  # Debian/Ubuntu
sudo dnf install cifs-utils  # RHEL/Fedora/Arch

# Create the mount point:
sudo mkdir -p /mnt/docker

# Mount the remote folder via SMB (replace with your user and IP):
sudo mount -t cifs -o username=your-username,uid=$(id -u),gid=$(id -g) //192.168.1.100/docker /mnt/docker
```

#### Clone and Configure (Locally in the Mount)

Once mounted, you can clone and manage the files directly inside the mount directory from your workstation:

```bash
# Go to mount directory (e.g., /Volumes/docker on macOS or /mnt/docker on Linux)
cd /Volumes/docker   # or cd /mnt/docker

# Clone your fork of the repository into the mount root:
git clone https://github.com/username/containers-synology.git .
```

1. Edit the global configuration `config.env` using your workstation IDE or local editor.
2. Propagate these shared variables to all individual application `.env` files:
   ```bash
   # Run LOCALLY on your workstation inside the mounted volume:
   just sync-env
   ```

#### Prepare Synology Storage Volume permissions (/volumeN/docker)

Before starting containers, you must determine which Storage Volume your Docker shared folder resides on (e.g., `volume1`, `volume2`, or `volume3` on multi-bay models like the DS923+) and stabilize file permissions.

1. **Verify Volume Number**: Log into DSM, open **File Station**, right-click your `docker` folder, and select **Properties**. Take note of the physical path (e.g., `/volume1/docker` or `/volume2/docker`).
2. **Update `config.env`**: Ensure `DOCKER_DATA=/volumeN/docker` is updated with your correct volume number.
3. **Stabilize Permissions (Via SSH)**: Run this once on your NAS to prevent container "Permission Denied" errors when reading/writing persistent config directories:
   ```bash
   ssh admin@192.168.1.100
   
   # Go to your active volume folder (replace volumeN with your actual volume, e.g. volume1):
   cd /volumeN/docker
   
   # Align owner and permissions to your service account (PUID 1031 / PGID 100)
   sudo chown -R 1031:100 .
   sudo chmod -R 775 .
   ```

#### Bootstrap Networks (On Synology NAS via SSH)

Bootstrap the required Docker external networks on the remote NAS (runs once):

```bash
ssh admin@192.168.1.100
cd /volume1/docker

# Run the networks bootstrap composition:
docker compose -f networking.yml up -d
```

#### Configure DSM Firewall

DSM -> Control Panel -> Security -> Firewall -> Edit Rules, add this rule above any deny-all rule:

| Source IP | Ports | Protocol | Action |
|-----------|-------|----------|--------|
| `172.16.0.0/255.240.0.0` | 1024-65535 | All | Allow |

#### Deploy Core Infrastructure via Synology ContainerManager

Now, open DSM and deploy Traefik and Dockhand directly via the Synology ContainerManager UI:

1. **Verify Networks**: Go to **ContainerManager -> Network** (you should see the 4 networks created during bootstrapping).
2. **Launch Traefik** (your reverse proxy):
   * Create a new project in ContainerManager pointing to `/volume1/docker/traefik`.
3. **Launch Dockhand** (your GitOps engine):
   * Create a new project in ContainerManager pointing to `/volume1/docker/dockhand`.

---

### Phase 2: Deploy Applications (From Workstation CLI / CI-CD)

Now that Dockhand and Traefik are running, you can deploy any application from your separate Stacks catalog using your workstation terminal.

#### Clone your Stacks Catalog (Workstation Only)

Clone your separate applications repository (`containers-stacks.git`) **only on your workstation** directly into the `_stacks/` folder:

```bash
git clone https://github.com/username/containers-stacks.git _stacks
```

> [!TIP]
> **The Hybrid Git Secrets Backup Pattern**:
> By keeping `_stacks/` as a normal folder clone (retaining its `.git/` folder inside so you can still run `git pull` cleanly), you can securely version and back up your encrypted local secrets directly inside your parent repository:
>
> 1. **Public Catalog Ignored**: All generic `compose.yaml` files inside `_stacks/` are completely ignored by this parent repository (configured via `.gitignore`).
> 2. **Private Secrets Tracked**: Any encrypted `.secrets.env` files (e.g., `_stacks/appname/.secrets.env`) are **automatically un-ignored**! They are tracked, committed, and safely backed up directly inside your private fork of this parent repository.
>
> To do this safely without leaking anything:
> * Keep your parent repository's **`main`** branch clean, tracking the public upstream (used to submit PRs).
> * Maintain a dedicated local branch named after your deployment (e.g., `wt-home` or `wt-labs`) to commit your private `.secrets.env` and `.env` files directly inside your `_stacks/` folder!

#### Connect Dockhand to your Git Catalog (Run Once)
Bootstrap your applications repository in Dockhand so it knows where to fetch compose files:
   ```bash
   # If public:
   just dockhand bootstrap https://github.com/username/containers-stacks.git
   
   # If private (with token):
   just dockhand bootstrap https://github.com/username/containers-stacks.git main password your-username <token>
   ```

#### Register and Sync your Apps

To register a stack and deploy it with its secrets, run:
   ```bash
   # Register the stack (one-time)
   just dockhand register homepage
   
   # Sync & deploy (automatically uploads local workstation .env and .secrets.env on the fly!)
   just dockhand sync homepage
   ```

---

## Directory Structure

```
/volume1/docker/
├── config.env                  # Single source of truth (LOCAL_DOMAIN, TZ, etc.)
├── networking.yml              # Docker networks (run once)
├── Justfile                    # Core task runner
│
├── forgejo/                    # Synology ContainerManager - git server
│   ├── docker-compose.yml
│   ├── .env
│   └── forgejo.just            # just forgejo <recipe>
├── traefik/                    # Synology ContainerManager - reverse proxy
│   └── docker-compose.yml
├── dockhand/                   # Synology ContainerManager - container manager
│   ├── docker-compose.yml
│   └── dockhand.just           # just dockhand <recipe>
├── komodo/                     # Synology ContainerManager - build & deploy
│   └── docker-compose.yml
├── vaultwarden/                # Synology ContainerManager - passwords
│   └── docker-compose.yml
│
├── _stacks/                    # Dockhand-managed stacks (separate git repo)
│   ├── beets/                  # Music library manager
│   ├── calibre/                # Ebook library
│   ├── emby/                   # Media server
│   ├── excalidraw/             # Whiteboard
│   ├── homepage/               # Dashboard
│   ├── joplin/                 # Note sync server
│   ├── navidrome/              # Music streaming (Subsonic)
│   ├── paperless/              # Document management
│   ├── vaultwarden/            # Password manager
│   └── renovate.json           # Automated image updates
│
├── _docs/                      # Documentation
└── _export/                    # Synology JSON imports (legacy)
```

---

## Configuration

### Shared Configuration (`config.env`)

All stacks share common variables defined in `config.env` at the repo root:

```bash
LOCAL_DOMAIN=yourdomain.com
TZ=Europe/Prague
DOCKER_DATA=/volume1/docker
NAS_IP=192.168.1.100
PUID=1026
PGID=100
TRAEFIK_NETWORK=traefik_proxy
```

Since Synology ContainerManager only reads `.env` from each stack's own directory, use `just sync-env` **locally on your workstation** (e.g., inside the `/Volumes/docker` mount) to propagate shared variables:

```bash
# Run LOCALLY on your workstation:
just sync-env       # Updates LOCAL_DOMAIN, TZ, etc. in all .env files
```

### Stack-Specific Configuration

Each stack has its own `.env` with stack-specific variables on top of the shared ones:

```
traefik/.env        -> TRAEFIK_HTTP_PORT, TRAEFIK_HTTPS_PORT, ...
dockhand/.env       -> DOCKHAND_PORT, ...
komodo/.env         -> KOMODO_PASSKEY, KOMODO_MONGO_PASSWORD, ...
forgejo/.env        -> FORGEJO_DB_TYPE, FORGEJO_SSH_PORT, ...
```

### Secrets

Infrastructure stacks (root level) use `.env.secrets` files encrypted as `.secrets.env` with SOPS/AGE.
Application stacks (`_stacks/`) have **no secrets committed** -- secrets are configured in the Dockhand UI (Config Sets) at deploy time.

---

## Usage Guide

### Justfile Commands

This repository uses [just](https://github.com/casey/just) as a task runner.
Recipes are organized into **modules** for each application:

```bash
just                            # Show all core commands
just --list dockhand            # Show Dockhand commands
just --list forgejo             # Show Forgejo commands
```

### Core Commands

```bash
just sync-env                   # Sync config.env -> all stack .env files
just validate                   # Validate all compose files
just validate-stack traefik     # Validate a specific stack
just validate-env               # Check .env files have required vars
just bootstrap-networks         # Create Docker networks (run ONCE)
just gen-services               # Generate SERVICES.md
```

### Forgejo Commands

```bash
just forgejo init               # Bootstrap data directory
just forgejo create-admin       # Create admin user (interactive)
just forgejo create-admin ops ops@example.com   # Custom user/email
just forgejo users              # List all users
just forgejo version            # Show Forgejo version
just forgejo backup             # Backup data to tarball
just forgejo restore <file>     # Restore from backup tarball
```

### Dockhand CLI Operations

Day-to-day stack deployments are extremely simple. You can use the full `just dockhand` commands, or the convenient, much shorter **`just d` alias**!

```bash
# 1. Register a new stack from your catalog (auto-detects repository)
just d register <appname>

# 2. Sync, push environment variables/secrets, and deploy!
just d sync <appname>
```

> [!TIP]
> **Convenient `just d` Shorthand**:
> You can use the short alias `just d` for any Dockhand command. For example:
> * `just d list` — Show all registered repositories and stacks
> * `just d status` — Check the deployment/sync status of all stacks
> * `just d info <stack>` — Deep details and sync status for a stack
> * `just d deploy <stack>` — Deploy or restart a stack on the NAS
> * `just d sync <stack> [force]` — Sync Git, upload `.env`, and deploy (pass `"true"` to force-recreate)

#### Environment & Secrets (Dynamic Injection)
When you run `just dockhand sync <appname>`, the CLI automatically:
- Decrypts and uploads **`.secrets.env`** (if encrypted via SOPS) as secure masked parameters.
- Parses and uploads **`.env`** variables as visible parameters.
- Triggers Dockhand to fetch from Git and launch the container on the NAS!

---

### Secrets Management (Infrastructure Stacks)

For core stacks managed directly via DSM ContainerManager:
```bash
just secrets-decrypt                            # Decrypt all .secrets.env
just secrets-encrypt                            # Encrypt all .env.secrets
just secrets-edit traefik/.secrets.env          # Edit encrypted file in place
```

---

### Typical Day-2 Workflow

Whenever you want to add or modify an application:
1. Edit your compose files or environment files inside your `_stacks/` folder.
2. Push your changes to your Git repository.
3. Sync and update the app instantly from your workstation terminal:
   ```bash
   just dockhand sync myapp
   ```

---

## Network Architecture

All services are accessed through Traefik reverse proxy. No direct port exposure (except Forgejo SSH on port 2222).

```
Client -> Synology DSM Reverse Proxy (443) -> Traefik (9980) -> Container
```

Each service needs:
1. **Traefik labels** in compose (routing rules)
2. **Synology DSM reverse proxy entry** (`subdomain.yourdomain.com:443` -> `localhost:9980`)
3. **DNS record** resolving subdomain -> NAS IP (`192.168.1.100`)

## URLs (after deployment)

All services accessed via HTTPS through Synology DSM reverse proxy on port 443.
Traefik runs internally on port 9980 (HTTP, firewall-blocked externally).

| Service | URL |
|---------|-----|
| Forgejo | https://forgejo.yourdomain.com |
| Traefik Dashboard | https://traefik.yourdomain.com/dashboard/ |
| Dockhand | https://dockhand.yourdomain.com |
| Dockhand (direct) | http://192.168.1.100:3080 |
| Komodo | https://komodo.yourdomain.com |

---

## 🌐 Multi-Environment Workflows (Git Worktrees)

If you manage multiple physical Synology NAS deployments (e.g., a **Home NAS** and a **Labs NAS**), you can collapse multiple configuration repositories down to **one single private development Git server** using **branch isolation** and **Git Worktrees**.

### 🏗️ Unified Branching Concept

Your central private Git repository manages separate, isolated environment branches:
* **`main`**: Tracks the pristine upstream infrastructure templates.
* **`wt-home`**: Holds your private, environment-specific Home NAS configurations and secrets.
* **`wt-labs`**: Holds your private, environment-specific Labs NAS configurations and secrets.

---

### 🌟 Sibling Worktree Mounts (Workstation Best Practice)

To manage these environments concurrently without switching branches or duplicating workspace folders, use the **sibling suffix pattern** appending `-wt-<env>` directly to your workspace `$PWD` prefix:

```bash
# 🏡 Setup Home NAS deployment worktree
git branch wt-home --track origin/wt-home
git worktree add $PWD-wt-home wt-home

# 🧪 Setup Labs NAS deployment worktree
git branch wt-labs --track origin/wt-labs
git worktree add $PWD-wt-labs wt-labs
```

This dynamically maps completely isolated sibling directories inside your development Workspace:
* `.../containers-synology/` (Pristine template branch - `main`)
* `.../containers-synology-wt-home/` (Your Home NAS workspace - `wt-home`)
* `.../containers-synology-wt-labs/` (Your Labs NAS workspace - `wt-labs`)

---

### 🎛️ Best Practice Multi-Remote Architecture

To maintain a secure firewall between public templates, your private server development, and deployment checkouts, set up your workspace remotes using this clean architecture:

| Remote Name | Target Git URL | Purpose |
|-------------|----------------|---------|
| **`upstream`** | `ssh://git@github.com/yourorg/containers-synology.git` | Public infrastructure template catalog (Read-only) |
| **`upstream-private`** | `ssh://git@forgejo.yourdomain.com:2222/username/containers-synology-upstream.git` | Your private central Gitea/Forgejo master repository (development upstream) |
| **`origin`** | `ssh://git@forgejo.yourdomain.com:2222/username/containers-synology.git` | Active environment/deployment remote configurations |
| **`gh`** | `git@github.com:yourorg/containers-synology-share.git` | Your public GitHub sharing remote (push-only for community) |
| **`stacks`** | `ssh://git@github.com/yourorg/containers-stacks.git` | Applications catalog repository |

#### Configure your remotes inside an active worktree (e.g., `wt-labs`):
```bash
# Point upstream back to public GitHub templates
git remote set-url upstream ssh://git@github.com/yourorg/containers-synology.git

# Set up your private Gitea remote for secure developments
git remote add upstream-private ssh://git@forgejo.yourdomain.com:2222/username/containers-synology-upstream.git 2>/dev/null || \
git remote set-url upstream-private ssh://git@forgejo.yourdomain.com:2222/username/containers-synology-upstream.git
```

---

### 🛡️ How to Resolve Pull Merges Instantly (Zero-Conflict Secrets)

When you pull base infrastructure updates from your private Gitea upstream into your active environment branch, Git might occasionally flag file conflicts on configurations you intentionally modified or hardcoded locally. 

Standard Git provides **fully automated strategies** that resolve all conflicts in 1 second without you having to manually inspect a single line:

#### Option A: Automatically keep YOUR local environment configurations (Recommended)
If there is any conflict, Git will merge everything cleanly, and automatically choose **your local configurations** (like custom paths, local volume mounts, or private settings) over the incoming changes:
```bash
# Abort any active stuck merge
git merge --abort 2>/dev/null

# Pull with automatic 'ours' strategy override
git pull upstream-private main --no-rebase -X ours
```

#### Option B: Automatically accept ALL incoming upstream configurations
If you want to overwrite your local configurations and take 100% of the incoming Gitea versions on conflict:
```bash
# Abort any active stuck merge
git merge --abort 2>/dev/null

# Pull with automatic 'theirs' strategy override
git pull upstream-private main --no-rebase -X theirs
```

---

### 🔀 git-cross Integration & Shielding

[`git-cross`](https://github.com/epcim/git-cross) is used to cleanly overlay the public application stacks catalog (`containers-stacks.git`) directly into your local `_stacks/` workspace directory.

#### The `.crossignore` Safeguard (Active Local Shield)
Because `git-cross` patches files from the public repository, we use a **`.crossignore`** file committed at your repository root to act as your **local shield**. Any files matching `.crossignore` will **never** be touched or overwritten by overlay syncs!

```text
# === .crossignore ===
# Protect your private settings, custom compose paths, and dashboard configs:
.env
.env.secrets
*.env*
docker-compose.override.yml
docusaurus/site/node_modules/
docusaurus/repos.json
homepage/config/services.yaml
homepage/config/bookmarks.yaml
homepage/config/settings.yaml
homepage/config/widgets.yaml
```

---

### 🚨 The Git Worktree Directory Assumption Bug

> [!IMPORTANT]
> **The Worktree File vs. Directory Bug**:
> In a standard main Git clone, `.git` is a **directory**.
> However, inside a **Git Worktree** (like your `wt-labs`), `.git` is a **text file** containing a reference pointer pointing back to the main repository database.
>
> Because `git-cross` attempts to create snapshot/stash rollback backups inside `.git/` assuming it is always a directory, running `git cross sync` will **crash** with:
> `mkdir .../.git: not a directory`

#### 💡 The Robust Solution: Always Use Replay!
To bypass this bug inside any Git Worktree, simply run **`git cross replay`**! 
* `git cross sync` tries to write delta backup snapshots inside `.git/`, which crashes.
* `git cross replay` completely bypasses the stashing step, pulls fresh files from its caches, and overlays your clean stacks folder perfectly while respecting your `.crossignore` shields!

```bash
# Run this inside any Git Worktree as your standard sync command:
git cross replay
```

---

### 🚀 Deploying to Live Hardware

When setting up your live NAS servers, clone your branch directly as the primary default branch:

#### On your Home Synology NAS via SSH:
```bash
git clone -b wt-home ssh://git@forgejo.yourdomain.com:2222/username/containers-synology.git /volume1/docker
```

#### On your Labs Synology NAS via SSH:
```bash
git clone -b wt-labs ssh://git@forgejo.yourdomain.com:2222/username/containers-synology.git /volume1/docker
```

---

## Documentation

- [DEPLOYMENT.md](_docs/DEPLOYMENT.md) - Step-by-step guide
- [ARCHITECTURE.md](_docs/ARCHITECTURE.md) - System design
- [NETWORKING.md](_docs/NETWORKING.md) - Network isolation
- [DESIGN.md](_docs/DESIGN.md) - Design decisions

