# Synology ContainerManager Repository

Docker container configurations for Synology NAS (DSM 7.3+).

## Quick Start

### 1. Clone to Synology
This repository is designed around a **Workstation-Mounted SMB Workflow**. You mount the remote NAS `/volume1/docker` folder locally on your workstation, allowing you to edit configurations, sync environments, and manage files using your local tools, while executing system-wide actions on the remote NAS.

### 0. Mount the NAS Folder (Locally on Workstation)

Mount the remote NAS `/volume1/docker` folder directly onto your workstation. This allows you to work with the filesystem directly from your local IDE (e.g. VS Code, Cursor) and run local CLI tools like `just`:

#### On macOS:
```bash
# Create the mount point:
mkdir -p /Volumes/docker

# Mount the remote folder via SMB (replace with your NAS credentials and IP):
mount_smbfs - //username@192.168.88.200/docker/ /Volumes/docker
```
*(On macOS, you can also mount this in Finder by pressing `CMD + K` and typing `smb://192.168.88.200/docker`)*

#### On Linux:
```bash
# Install cifs-utils if needed:
sudo apt install cifs-utils  # Debian/Ubuntu
sudo dnf install cifs-utils  # RHEL/Fedora/Arch

# Create the mount point:
sudo mkdir -p /mnt/docker

# Mount the remote folder via SMB (replace with your user and IP):
sudo mount -t cifs -o username=your-username,uid=$(id -u),gid=$(id -g) //192.168.88.200/docker /mnt/docker
```

### 1. Clone and Configure (Locally in the Mount)

Once mounted, you can clone and manage the files directly inside the mount directory from your workstation:

```bash
# Go to mount directory (e.g., /Volumes/docker on macOS or /mnt/docker on Linux)
cd /Volumes/docker   # or cd /mnt/docker

# Clone your fork of the repository into the mount root:
git clone https://github.com/epcim/containers-synology.git .
```

1. Edit the global configuration `config.env` using your workstation IDE or local editor.
2. Propagate these shared variables to all individual application `.env` files:
   ```bash
   # Run LOCALLY on your workstation inside the mounted volume:
   just sync-env
   ```

### 2. Pull Images (Optional — On Synology NAS via SSH)

> [!NOTE]
> This step is strictly optional. Docker Compose and ContainerManager will automatically download any missing images when you deploy your projects.
>
> All services should use specific, pinned image versions (avoid `latest`). The versions listed below are **strictly examples**—always consult the individual stack `docker-compose.yml` or `compose.yaml` files for the exact correct image versions to pull.

If you want to pre-cache the required base images, connect to your NAS via SSH:

```bash
ssh admin@<NAS_IP>
cd /volume1/docker

# Docker Hub
docker pull traefik:v3.2
docker pull fnsys/dockhand:latest
docker pull mongo:7

# ghcr.io (required only if you need CLI authentication)
echo "YOUR_GITHUB_PAT" | docker login ghcr.io -u YOUR_GITHUB_USERNAME --password-stdin
docker pull ghcr.io/homarr-labs/homarr:v1.48.0
docker pull ghcr.io/moghtech/komodo-core:latest
docker pull ghcr.io/moghtech/komodo-periphery:latest
```

> [!TIP]
> **Avoid terminal logins**: You can configure `ghcr.io` directly in DSM so ContainerManager pulls images automatically without needing SSH credentials:
> 1. Open **ContainerManager** on DSM.
> 2. Go to **Registry** ➔ **Settings** ➔ click **Add**.
> 3. Enter Registry URL `https://ghcr.io` and fill in your GitHub Username and Personal Access Token (PAT).

### 3. Bootstrap Networks (On Synology NAS via SSH)

Bootstrap the required Docker external networks on the remote NAS (runs once):

```bash
ssh admin@<NAS_IP>
cd /volume1/docker

# Run the networks bootstrap composition:
docker compose -f networking.yml up -d
```

### 4. Configure DSM Firewall

Docker containers communicate over internal bridge networks (`172.16.0.0/12`). The Synology DSM firewall blocks this traffic by default, preventing Traefik from routing to containers.

**DSM -> Control Panel -> Security -> Firewall -> Edit Rules**, add this rule **above any deny-all rule**:

| Source IP | Ports | Protocol | Action |
|-----------|-------|----------|--------|
| `172.16.0.0/255.240.0.0` | 1024-65535 | All | Allow |

This allows Docker inter-container traffic on high ports. Without this rule, Traefik can serve its own dashboard (`api@internal`) but cannot forward requests to any other container.

### 5. Deploy Infrastructure via ContainerManager

1. **Verify networks**: ContainerManager -> Network (should show 4 networks)

2. **Traefik** (reverse proxy):
   - Path: `/docker/traefik`

3. **Dockhand** (container management UI):
   - Path: `/docker/dockhand`

4. **Other infrastructure**:
   - `/docker/komodo` - Build & deployment system
   - `/docker/homarr` - Dashboard (or use Homepage from _stacks)
   - `/docker/forgejo` (Optional — git server)
     *Note: This is only needed if you want a self-hosted Git server for GitOps. If you are using Dockhand's local folder mount workflow (`file:///data/local-stack`), you do not need to deploy Forgejo.*

### 6. Bootstrap Dockhand with Stacks

Once Dockhand is running, auto-configure Dockhand to manage
all `_stacks/` from the git repo.

This repository uses **two git repos**:

| Repo | Contains | Dockhand role |
|------|----------|---------------|
| `containers-synology.git` | Infrastructure stacks (traefik, dockhand, forgejo, etc.) | Not managed by Dockhand |
| `containers-stack.git` | Application stacks (`_stacks/` submodule) | Managed by Dockhand |

> [!TIP]
> **Recommended Workflow (Using Forks & Submodules)**:
> 1. **Fork both repositories** to your own GitHub, Forgejo, or Git server so you can commit your customized domain rules, secrets, and stacks.
> 2. **Choose your `_stacks/` folder linking style**:
>    * **Option A: Tracked Git Submodule (Recommended)**: Comment out `_stacks` from your `.gitignore` and add your fork as a submodule:
>      `git submodule add <your-fork-url> _stacks`. This keeps your infrastructure and application stacks version-controlled together.
>    * **Option B: Unlinked Local Folder (Simpler)**: Just clone your fork directly: `git clone <your-fork-url> _stacks`. The root `.gitignore` already ignores `_stacks/` by default so your main repo stays clean without any explicit submodule linking! Both ways are 100% supported.

```bash
# One command: creates credential, repo, and registers all stacks
just dockhand bootstrap https://github.com/epcim/containers-stacks.git
git clone https://github.com/epcim/containers-stacks.git _stacks

# With authentication (private repo)
just dockhand bootstrap <uri> main password admin <token>

# Then deploy everything
just dockhand excalidraw
just dockhand deploy-all
```

Or step by step:

```bash
just dockhand health                    # Verify API reachable
just dockhand add-cred forgejo none     # Create git credential (public repo)
just dockhand add-repo containers-stack https://forgejo.example.familyds.net/org/containers-stack.git
just dockhand add-stacks <repo-id>      # Scan _stacks/ and register all
just dockhand sync-all                  # Pull latest from git
just dockhand deploy-all                # Deploy all stacks
```

## Structure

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

## Configuration

### Shared Configuration (`config.env`)

All stacks share common variables defined in `config.env` at the repo root:

```bash
LOCAL_DOMAIN=example.familyds.net
TZ=Europe/Prague
DOCKER_DATA=/volume1/docker
NAS_IP=172.31.2.12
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
Application stacks (`_stacks/`) have **no secrets committed** -- secrets are configured
in the Dockhand UI (Config Sets) at deploy time.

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

### Dockhand Commands

```bash
# Bootstrap (one-shot setup: registries + credential + repo + all stacks)
just dockhand bootstrap <stacks-repo-url>               # Public repo, no auth
just dockhand bootstrap <stacks-repo-url> main password admin <token>  # Private

# Container registries (for image scanning/updates - run early)
just dockhand add-registry ghcr https://ghcr.io         # Public, no auth
just dockhand add-registry private https://reg.example.com user pass  # With auth

# Credential + repo management
just dockhand health                                    # Check API reachable
just dockhand add-cred forgejo none                     # Public access credential
just dockhand add-cred forgejo password admin <token>   # Authenticated credential
just dockhand add-repo <name> <url> [branch] [cred-id]  # Add git repository

# Stack management
just dockhand list              # Show credentials, repos, stacks
just dockhand add-stacks <id>   # Scan _stacks/ and register to repo <id>
just dockhand sync-all          # Pull latest from git for all stacks
just dockhand deploy navidrome  # Deploy a single stack
just dockhand deploy-all        # Deploy all stacks

# Secrets (configured per-stack, not committed to git)
just dockhand set-secret joplin POSTGRES_PASSWORD "s3cret"
just dockhand load-secrets homepage /path/to/secrets.env
```

The Dockhand API URL defaults to `http://localhost:3080`. Override with:

```bash
DOCKHAND_API=http://nas:3080 just dockhand health
```

### Secrets Management (Infrastructure Stacks)

```bash
just secrets-decrypt                            # Decrypt all .secrets.env
just secrets-encrypt                            # Encrypt all .env.secrets
just secrets-edit traefik/.secrets.env          # Edit encrypted file in place
```

### Changing Shared Config (LOCAL_DOMAIN, TZ, etc.)

1. **Locally on Workstation**: Edit `config.env` inside your mount.
2. **Locally on Workstation**: Run `just sync-env` to propagate changes to all `.env` files.
3. **On Remote NAS (SSH)**: Force-recreate affected stacks in ContainerManager to apply the updated environment variables.

**Locally on your workstation inside `/Volumes/docker`:**
```bash
vim config.env
just sync-env
```

**On the remote NAS (via SSH):**
```bash
cd /volume1/docker
docker compose -f traefik/docker-compose.yml up -d --force-recreate
```

### Typical Day-2 Workflow

```bash
# Add a new stack to containers-stack repo, push to Forgejo, then:
just dockhand sync-all          # Pull latest from git
just dockhand add-stacks <id>   # Register any new stacks (pass repo ID)
just dockhand deploy myapp      # Deploy the new stack
```

## Network Architecture

All services are accessed through Traefik reverse proxy. No direct port exposure
(except Forgejo SSH on port 2222).

```
Client -> Synology DSM Reverse Proxy (443) -> Traefik (9980) -> Container
```

Each service needs:
1. **Traefik labels** in compose (routing rules)
2. **Synology DSM reverse proxy entry** (`subdomain.example.familyds.net:443` -> `localhost:9980`)
3. **DNS record** resolving subdomain -> NAS IP (`172.31.2.12`)

## URLs (after deployment)

All services accessed via HTTPS through Synology DSM reverse proxy on port 443.
Traefik runs internally on port 9980 (HTTP, firewall-blocked externally).

| Service | URL |
|---------|-----|
| Forgejo | https://forgejo.example.familyds.net |
| Traefik Dashboard | https://traefik.example.familyds.net/dashboard/ |
| Dockhand | https://dockhand.example.familyds.net |
| Dockhand (direct) | http://172.31.2.12:3080 |
| Komodo | https://komodo.example.familyds.net |

## Documentation

- [DEPLOYMENT.md](_docs/DEPLOYMENT.md) - Step-by-step guide
- [ARCHITECTURE.md](_docs/ARCHITECTURE.md) - System design
- [NETWORKING.md](_docs/NETWORKING.md) - Network isolation
- [DESIGN.md](_docs/DESIGN.md) - Design decisions
