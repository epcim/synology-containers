# Design Document - Synology ContainerManager Repository

## Overview

This repository serves as the single source of truth for Docker container configurations on a Synology NAS running DSM 7.3 with ContainerManager. It supports two deployment methods: direct Synology ContainerManager for infrastructure, and Dockhand for application stacks.

## Design Goals

1. **Reproducibility** - Any container can be recreated from repo definitions
2. **Portability** - Configurations work across Synology models and deployment targets
3. **Simplicity** - Clear conventions, minimal tooling required
4. **Safety** - Secrets separated from code, data persistence guaranteed
5. **Network Isolation** - All services behind Traefik reverse proxy, no direct port exposure

## Deployment Methods

### Two-Tier Deployment Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                 Synology ContainerManager                    │
│           (Infrastructure - deploy first via DSM UI)        │
│                                                              │
│  traefik/     dockhand/     komodo/     homarr/             │
│  (proxy)      (stacks)      (builds)    (dashboard)         │
└─────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────┐
│                      Dockhand                                │
│              (Application stacks - GitOps)                   │
│                                                              │
│  _stacks/excalidraw/   _stacks/vaultwarden/   _stacks/wikijs/│
└─────────────────────────────────────────────────────────────┘
```

| Method | Use Case | Volume Paths | Network |
|--------|----------|--------------|---------|
| **Synology ContainerManager** | Infrastructure (traefik, dockhand, komodo) | `${DOCKER_DATA}/app/data:/data` | `traefik_proxy` |
| **Dockhand** | Application stacks | `./data:/data` (relative) | `net_isolated` + `traefik_proxy` |

## Directory Structure

```
/volume1/docker/              ← Repository root on Synology
│
├── networking.yml            ← Docker networks (bootstrap once)
├── config.env                ← Repository-wide settings
│
├── traefik/                  ← Synology CM: reverse proxy
├── dockhand/                 ← Synology CM: stack manager
├── komodo/                   ← Synology CM: build system
├── homarr/                   ← Synology CM: dashboard
├── vaultwarden/              ← Synology CM: passwords
│
├── _stacks/                  ← Dockhand: application stacks
│   ├── excalidraw/
│   ├── vaultwarden/          ← Same app, different deployment method
│   └── wikijs/
│
├── _docs/                    ← Documentation
├── _export/                  ← Legacy Synology JSON exports
│
└── appname/                  ← Runtime data (gitignored)
    └── data/
```

**Key Principles**: 
- **Root level directories** = Synology ContainerManager deployments
- **`_stacks/`** = Dockhand-managed stacks with relative paths
- **`_` prefix** = Configuration/scripts/docs (version controlled)
- **No prefix** = Application runtime data (gitignored, backed up)

## Volume Path Strategy

### Synology ContainerManager (root level stacks)

Uses `${DOCKER_DATA}` environment variable for absolute paths:

```yaml
volumes:
  - ${DOCKER_DATA}/appname/config:/config
  - ${DOCKER_DATA}/appname/data:/data
```

Requires `.env` with `DOCKER_DATA=/volume1/docker`.

### Dockhand (`_stacks/`)

Uses relative paths - Dockhand auto-translates:

```yaml
volumes:
  - ./data:/data
  - ./config:/config
```

**Why relative paths for Dockhand?**
- Dockhand stores stacks in `DATA_DIR` and translates `./` to absolute paths
- With matching paths mount (`${DOCKER_DATA}:${DOCKER_DATA}`), translation works seamlessly
- No `DOCKER_DATA` variable needed in stack compose files

### Secrets Management (SOPS + AGE)

Secrets are encrypted with SOPS using AGE keys, allowing them to be safely committed to git.

```
/volume1/docker/
├── .sops.yaml                    ← SOPS configuration with AGE public key
│
├── traefik/                      ← Synology CM stack
│   ├── docker-compose.yml
│   ├── .env.enc                  ← Encrypted secrets (committed)
│   ├── .env                      ← Decrypted secrets (gitignored)
│   └── .env.example              ← Template (committed)
│
└── _stacks/appname/              ← Dockhand stack
    ├── compose.yaml
    └── .env.example              ← Template only (Dockhand uses Config Sets)
```

**Workflow**:
1. Copy `.env.example` → `.env`, fill in real secrets
2. Encrypt: `just encrypt-secrets`
3. Commit `.env.enc` files to git
4. On Synology (SSH): `just decrypt-secrets`
5. Deploy via ContainerManager or Dockhand

**Dockhand stacks**: Use Dockhand Config Sets for environment variables instead of `.env` files.

### Network Architecture

All services are accessed through Traefik reverse proxy on port 9980. No direct port exposure.

```
┌─────────────────────────────────────────────────────────────┐
│                        Internet / LAN                        │
│                              │                               │
│                         port 9980                            │
│                              ▼                               │
│  ┌───────────────────────────────────────────────────────┐  │
│  │                    Traefik                             │  │
│  │              (traefik_proxy network)                   │  │
│  └───────────────────────────────────────────────────────┘  │
│           │                    │                    │        │
│           ▼                    ▼                    ▼        │
│  ┌─────────────┐      ┌─────────────┐      ┌─────────────┐  │
│  │   homarr    │      │  dockhand   │      │   wikijs    │  │
│  │ (CM stack)  │      │ (CM stack)  │      │ (Dockhand)  │  │
│  └─────────────┘      └─────────────┘      └─────────────┘  │
│                                                   │          │
│                                            net_isolated      │
│                                                   │          │
│                                            ┌─────────────┐  │
│                                            │  wikijs-db  │  │
│                                            │ (postgres)  │  │
│                                            └─────────────┘  │
└─────────────────────────────────────────────────────────────┘
```

**Networks** (defined in `networking.yml`):

| Network | Purpose | External Access |
|---------|---------|-----------------|
| `traefik_proxy` | Services exposed via Traefik | Yes (port 9980) |
| `net_isolated` | Database/backend isolation | No |
| `net_internal` | Container-to-container only | No |
| `net_iot` | IoT device communication | Configurable |

**Network Defaults by Deployment Method**:

| Method | Networks | Rationale |
|--------|----------|-----------|
| **Synology CM** | `traefik_proxy` | Infrastructure needs proxy access |
| **Dockhand** | `net_isolated` + `traefik_proxy` | Apps isolated, exposed only via Traefik |

**Decision**: No direct port exposure. All services accessed through Traefik reverse proxy.

### Ignore Labels

Synology ContainerManager stacks include labels to prevent Dockhand/Komodo from managing them:

```yaml
labels:
  - "dockhand.ignore=true"
  - "komodo.ignore=true"
```

This ensures clear separation: Synology CM manages infrastructure, Dockhand/Komodo manage application stacks.

## Container Lifecycle

### Synology ContainerManager Stacks

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│  1. Define      │     │  2. Import      │     │  3. Run         │
│  (edit in repo) │────▶│  (DSM UI)       │────▶│  (CM manages)   │
│                 │     │                 │     │                 │
│ traefik/        │     │ Project→Create  │     │ Start/Stop      │
│ docker-compose  │     │ Path: /docker/  │     │ Logs/Terminal   │
│ .yml + .env     │     │ traefik         │     │ Updates         │
└─────────────────┘     └─────────────────┘     └─────────────────┘
```

### Dockhand Stacks

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│  1. Define      │     │  2. Add Stack   │     │  3. Deploy      │
│  (edit in repo) │────▶│  (Dockhand UI)  │────▶│  (Dockhand)     │
│                 │     │                 │     │                 │
│ _stacks/app/    │     │ Add from git or │     │ GitOps sync     │
│ compose.yaml    │     │ local path      │     │ Auto-updates    │
└─────────────────┘     └─────────────────┘     └─────────────────┘
```

## Dockhand Configuration

Dockhand is deployed via Synology ContainerManager with matching paths:

```yaml
volumes:
  - ${DOCKER_DATA}:${DOCKER_DATA}           # /volume1/docker:/volume1/docker
environment:
  - DATA_DIR=${DOCKER_DATA}/dockhand/data   # /volume1/docker/dockhand/data
```

**Why matching paths?**
- Compose files with `./data:/data` resolve to absolute paths inside Dockhand
- Docker daemon receives these paths and looks for them on host
- With matching mount, paths exist at same location inside and outside container

**Dockhand stores**:
- `/volume1/docker/dockhand/data/dockhand.db` - SQLite database
- `/volume1/docker/dockhand/data/stacks/` - Git-pulled stack files

## Stack Repository Options

| Option | Description | Use Case |
|--------|-------------|----------|
| **This repo** | `_stacks/` directory | Simple, single-repo setup |
| **External git repo** | Dockhand pulls from git URL | Separate versioning per stack |
| **Local path** | Point to `/volume1/docker/_stacks/app` | Hybrid approach |

**Current design**: `_stacks/` in this repo, Dockhand adds stacks via local path or git.

## Backup Strategy

```
Hyper Backup Job: "Docker Data"
├── /volume1/docker/traefik/data/    ✅ Include (certs, config)
├── /volume1/docker/dockhand/data/   ✅ Include (database, stacks)
├── /volume1/docker/vaultwarden/     ✅ Include (passwords!)
├── /volume1/docker/appname/         ✅ Include (app runtime data)
├── /volume1/docker/_stacks/         ⚠️  Optional (in git anyway)
├── /volume1/docker/_docs/           ⚠️  Optional (in git anyway)
└── /volume1/docker/.git/            ❌ Exclude
```

**Rationale**: App data is critical and changes frequently. Config files in `_` dirs are in git but local backup provides defense in depth.

## Security Considerations

| Concern | Mitigation |
|---------|------------|
| Secrets in git | Encrypted with SOPS+AGE (`.env.enc`), plaintext `.env` gitignored |
| Privileged containers | Explicitly forbidden unless documented exception |
| Root in containers | PUID/PGID for linuxserver.io images |
| Network exposure | Bridge networks by default, explicit port mappings |
| Image trust | Prefer official images, pin versions in production |
| AGE key management | Keys stored securely on deployment targets, not in repo |

## Conventions Summary

| Item | Convention | Example |
|------|------------|---------|
| Config directories | `_` prefix | `_stack/`, `_export/` |
| App data directories | No prefix, lowercase | `minio/`, `vaultwarden/` |
| Stack directory | lowercase, hyphenated | `_stack/home-assistant/` |
| Compose file | `docker-compose.yml` | Not `.yaml` |
| Container name | lowercase, matches app | `container_name: vaultwarden` |
| JSON export | `appname.syno.json` | `minio.syno2.json` |
| Timezone | Always set | `TZ=Europe/Prague` |
| Restart policy | Always set | `restart: unless-stopped` |
