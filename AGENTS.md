# AGENTS.md - Synology ContainerManager Repository

> Guidelines for AI agents working in this Synology Docker/ContainerManager repository.
> Target: Synology DSM 7.3 with ContainerManager package.

## Repository Purpose

This repository manages Docker containers for Synology NAS with **two deployment methods**:

1. **Synology ContainerManager** - Core infrastructure deployed directly via DSM UI
2. **Dockhand** - Application stacks deployed via Dockhand's GitOps workflow

When deployed, this repo is cloned to `/volume1/docker` on the Synology NAS.

## Two-Repo Architecture

| Repo | Contains | Managed by |
|------|----------|------------|
| `containers-synology.git` (this repo) | Infrastructure stacks, Justfile, config, docs | Synology ContainerManager |
| `containers-stack.git` (`_stacks/` submodule) | Application stacks | Dockhand via Git |

Dockhand clones `containers-stack.git` and deploys stacks from it. Compose paths
in Dockhand are relative to that repo's root (e.g., `homepage/compose.yaml`).

## Directory Structure

```
/volume1/docker/                 # Repository root on Synology
│
├── config.env                   # Single source of truth (LOCAL_DOMAIN, TZ, DNS_IP, etc.)
├── networking.yml               # Docker networks definition (run once)
├── Justfile                     # Core task runner (mod imports below)
│
├── forgejo/                     # Synology ContainerManager - git server
│   ├── docker-compose.yml
│   ├── .env
│   └── forgejo.just             # just forgejo <recipe>
├── traefik/                     # Synology ContainerManager - reverse proxy
│   ├── docker-compose.yml
│   └── .env
├── dockhand/                    # Synology ContainerManager - container manager
│   ├── docker-compose.yml
│   ├── .env
│   └── dockhand.just            # just dockhand <recipe>
├── komodo/                      # Synology ContainerManager - build system
│   ├── docker-compose.yml
│   └── .env
├── vaultwarden/                 # Synology ContainerManager - passwords
│   ├── docker-compose.yml
│   └── .env
│
├── _stacks/                     # Dockhand-managed stacks (separate git repo)
│   ├── AGENTS.md                # Stack-specific agent rules
│   ├── renovate.json            # Automated image updates
│   ├── beets/
│   ├── calibre/
│   ├── emby/
│   ├── excalidraw/
│   ├── gonic/
│   ├── homepage/
│   ├── homarr/
│   ├── joplin/
│   ├── minio/
│   ├── navidrome/
│   ├── paperless/
│   └── vaultwarden/
│
├── _docs/                       # Documentation
│   ├── DESIGN.md
│   ├── ARCHITECTURE.md
│   ├── NETWORKING.md
│   └── DEPLOYMENT.md
│
├── _export/                     # Synology JSON exports (legacy)
├── AGENTS.md
└── .gitignore
```

**Key Conventions**:
- **Root level** (`traefik/`, `dockhand/`, `forgejo/`, etc.) = Synology ContainerManager deployments
- **`_stacks/`** = Dockhand-managed stacks (separate git repo `containers-stack.git`)
- **`_` prefix** = config/scripts/docs (version controlled)
- **`*.just` files** = Justfile modules, imported via `mod` in the root Justfile

## Justfile Module Structure

Recipes are organized into modules per application:

```
Justfile                        # Core: validate, sync-env, secrets, gen-services
├── dockhand/dockhand.just      # just dockhand <recipe>
└── forgejo/forgejo.just        # just forgejo <recipe>
```

```bash
just                            # Show core commands
just --list dockhand            # Show Dockhand commands
just --list forgejo             # Show Forgejo commands
```

**Important for `.just` mod files**: Just's tokenizer parses the entire file
for `{{ }}` interpolation. Multiline Python with method calls (e.g., `json.load()`)
causes parse errors. Use single-line `python3 -c "import sys,json;..."` instead.

**Important for Fish-based `.just` recipes**: Module recipes use `fish -c`.
Avoid storing multiline command output in fish variables when the data will be
parsed later. Fish treats command substitution output as a list and quoted
expansion can collapse line structure in surprising ways.

- Prefer direct pipelines into the consumer:
  `sops -d --output-type dotenv file | jq -Rn '...'`
- If reuse is needed, prefer a small local fish function over storing multiline
  content in memory variables
- Use bare `()` for command substitution; quoted `"(...)"` is a literal string,
  not execution
- For recipes that accept user-supplied file paths, prefer `[no-cd]` so
  relative paths resolve from the caller's working directory

## Deployment Methods

### Method 1: Synology ContainerManager (Infrastructure)

For core infrastructure that must be deployed first:

| Stack | Purpose | Deploy Order |
|-------|---------|--------------|
| `traefik/` | Reverse proxy (port 9980) | 1st |
| `dockhand/` | Container management UI | 2nd |
| `komodo/` | Build & deployment system | 2nd |
| `vaultwarden/` | Password manager | 3rd |
| `forgejo/` | Git server (Optional) | 3rd (needed only for self-hosted GitOps; optional if local `file:///` used) |

**Deployment**:
1. DSM -> ContainerManager -> Project -> Create
2. Path: `/docker/traefik` (or other stack name)
3. ContainerManager reads `docker-compose.yml` and `.env`

**Volume paths**: Use `${DOCKER_DATA}/appname/data:/data` pattern

### Method 2: Dockhand (Application Stacks)

For application stacks managed via Dockhand's GitOps:

**Bootstrap** (one-shot after Dockhand is running):
```bash
just dockhand bootstrap https://forgejo.example.com/org/containers-stack.git
```

This creates: git credential -> git repository -> registers all stacks -> syncs.

**Individual operations**:
```bash
just dockhand add-stacks <repo-id>  # Register stacks from _stacks/
just dockhand sync-all              # Pull latest from git
just dockhand deploy homepage       # Deploy a stack
just dockhand deploy-all            # Deploy all stacks
just dockhand set-secret joplin POSTGRES_PASSWORD "s3cret"
just dockhand info joplin           # Check sync status, errors, env vars
just dockhand status                # Show all running stacks and containers
just dockhand list                  # Show git credentials, repos, stacks
```

**Volume paths**: Use named volumes or bind mounts to host paths (no `DOCKER_DATA`)

## Shared Environment Variables (`config.env`)

| Variable | Example Value | Purpose |
|----------|---------------|---------|
| `LOCAL_DOMAIN` | `example.familyds.net` | Routing domain for Traefik Host rules |
| `TZ` | `Europe/Prague` | Container timezone |
| `PUID` | `1031` | Synology service user ID for all Docker containers |
| `PGID` | `100` | Synology group ID for file permissions |
| `DOCKER_DATA` | `/volume1/docker` | Base path for Docker data (CM stacks only) |
| `NAS_IP` | `172.31.2.12` | NAS LAN IP for DNS records |
| `DNS_IP` | `172.31.2.1` | LAN DNS server (router) for container DNS resolution |
| `TRAEFIK_NETWORK` | `traefik_proxy` | Name of the external Traefik network |

Propagate to all `.env` files: `just sync-env` (run locally on your workstation, never on remote)

When renaming variables in `config.env`, the old name remains in `.env` files
as an orphan (`sync-env` only adds/updates, never removes).

## Build/Lint/Test Commands

```bash
just validate                   # Validate all compose files
just validate-stack <name>      # Validate a specific stack
just validate-env               # Check .env files have required vars
just sync-env                   # Sync config.env -> all stack .env files (run LOCALLY)
just bootstrap-networks         # Create Docker networks (run ONCE)
just gen-services               # Generate SERVICES.md
```

## Docker Compose Conventions

### File Naming
- Synology CM stacks: `docker-compose.yml`
- Dockhand stacks: `compose.yaml`
- Environment file: `.env` in same directory

### Image Pinning (Renovate)

Always add a Renovate comment above the image line:

```yaml
# renovate: datasource=docker depName=vendor/image
image: vendor/image:1.2.3
```

For Dockerfiles:
```dockerfile
# renovate: datasource=docker depName=node
FROM node:20-alpine
```

Renovate policy (from `renovate.json`):
- Minor + major updates only (patch disabled)
- 14-day stabilization delay (30 days for major)
- Images tagged `latest` are skipped (no semver to track)

### Network Configuration

```yaml
networks:
  traefik_proxy:
    external: true
```

All stacks join `traefik_proxy` network for reverse proxy access.

Available networks (defined in `networking.yml`):

| Network | Purpose | Masquerade |
|---------|---------|------------|
| `traefik_proxy` | Reverse proxy access | Yes (default) |
| `net_isolated` | No external access (`internal: true`) | N/A |
| `net_internet` | Internet access | Yes (default) |
| `net_lan` | LAN access | Yes (default) |

### Restart Policy
```yaml
restart: unless-stopped
```

### Ignore Labels (Synology CM stacks only)

Synology ContainerManager stacks must include ignore labels to prevent
Dockhand/Komodo from managing them:

```yaml
labels:
  - "dockhand.ignore=true"
  - "komodo.ignore=true"
```

## Secrets Management

### Infrastructure stacks (root level)

Use `.env.secrets` files encrypted as `.secrets.env` with SOPS/AGE:

```bash
just secrets-decrypt            # .secrets.env -> .env.secrets
just secrets-encrypt            # .env.secrets -> .secrets.env
just secrets-edit <file>        # Edit encrypted file in place
```

### Application stacks (`_stacks/`)

**No secrets committed.** Secrets are set via Dockhand:

```bash
just dockhand set-secret <stack> <key> <value>
just dockhand load-secrets <stack> /path/to/secrets.env
```

## Traefik Labels

```yaml
labels:
  - "traefik.enable=true"
  - "traefik.http.routers.appname.rule=Host(`appname.${LOCAL_DOMAIN}`)"
  - "traefik.http.routers.appname.entrypoints=web"
  - "traefik.http.services.appname.loadbalancer.server.port=8080"
```

## DSM Firewall

Docker containers require a DSM firewall rule to communicate:

| Source IP | Ports | Protocol | Action |
|-----------|-------|----------|--------|
| `172.16.0.0/255.240.0.0` | All | All | Allow |

Without this rule, containers cannot reach each other, the LAN, or the internet.

## Common Synology User/Group IDs

| User/Group | Typical ID | Notes |
|------------|------------|-------|
| admin | 1024 | Default admin |
| First user | 1026 | First created user |
| Service user | 1031 | Shared service account for all Docker containers (PUID default) |
| users | 100 | Default group (PGID default) |

Verify with: `id <username>` via SSH.

## AI Agent Operational Rules & Lessons Learned (Session Insights)

Future agents working on this repository must strictly adhere to these architectural rules and system design insights:

### 1. No Deployment Workarounds or Logic Hacks
* **Rule**: Do not write complex custom scripts or env-override logic inside `entrypoint.sh` or `compose.yaml` to handle private custom configurations (such as custom `repos.json` files for private cheatsheets).
* **Architectural Solution**: Treat the aplikační katalog (`containers-stacks`) as a **private fork** on the local Forgejo server. This allows users to freely commit private `.env` files and `repos.json` configurations directly into their private fork without polluting the upstream open-source templates.
* **Fallback Design**: Ensure default configurations (like `docusaurus-empty` named volumes and default environmental variables) are safe and non-blocking so the public repo works out-of-the-box.

### 2. Sibling Worktree & Replay Synchronization
* **Issue**: Editing files directly on disk across both parent (`containers-synology-upstream`) and sibling worktrees (`containers-synology-wt-stdl`) creates untracked or unstaged modifications. When pulling or running `git cross replay`, these modifications cause git merge conflicts or get "downgraded" to older versions.
* **Rule**: Always perform and commit edits in the parent repository (`containers-synology-upstream`) first, push them upstream, and then let the user pull or replay them cleanly on their worktrees. Avoid writing files directly to sibling worktrees unless absolutely necessary.

### 3. Keep Public & Private Upstream Remotes in Sync
* **Issue**: `git cross replay` fetches and patches files from the public GitHub upstream remote (`gh` / `epcim/containers-synology.git`), whereas daily development is pushed to the private Gitea remote (`origin`).
* **Rule**: Any architectural changes, `Justfile` recipes, or README updates must be pushed to **both** Gitea (`origin`) and GitHub (`gh`) to prevent `git cross replay` from fetching old files and downgrading the local working directory.

### 4. Justfile Path Resolution Scope
* **Issue**: The `justfile_directory()` function inside imported modules (e.g., `dockhand/dockhand.just` imported via `mod`) evaluates to the **root Justfile's folder** (repository root), not the module's folder.
* **Rule**: Path references inside imported modules must resolve directly from the root level. For example, use `STACKS_DIR := justfile_directory() / "_stacks"` instead of traversing up with `..`.

### 5. Secure Host Path Volume Mount Fallbacks
* **Issue**: Relative host bind-mounts (like `./empty`) fail in socket-mounted container managers (such as Dockhand) because the path resolves incorrectly on the remote daemon.
* **Rule**: Always define safe named volume fallbacks (e.g., `${LOCAL_DOCS_PATH:-docusaurus-empty}`) inside `compose.yaml` to ensure clean container boots even if host environment paths are missing.

---

## References

- [_docs/DESIGN.md](_docs/DESIGN.md) - Design decisions
- [_docs/ARCHITECTURE.md](_docs/ARCHITECTURE.md) - Architecture and runbooks
- [_docs/DEPLOYMENT.md](_docs/DEPLOYMENT.md) - Step-by-step deployment guide
- [_docs/NETWORKING.md](_docs/NETWORKING.md) - Network isolation design
- [_stacks/AGENTS.md](_stacks/AGENTS.md) - Dockhand stack creation rules
