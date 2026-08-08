# Architecture - Synology ContainerManager Repository

## System Context

```
┌─────────────────────────────────────────────────────────────────┐
│                        Synology NAS                              │
│                        DSM 7.3                                   │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │                   ContainerManager                         │  │
│  │  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐       │  │
│  │  │  Projects   │  │ Containers  │  │  Registry   │       │  │
│  │  │  (Compose)  │  │  (Single)   │  │  (Images)   │       │  │
│  │  └──────┬──────┘  └──────┬──────┘  └─────────────┘       │  │
│  │         │                │                                │  │
│  │         │ Import from    │ Import from                    │  │
│  │         ▼                ▼                                │  │
│  └─────────────────────────────────────────────────────────────┘│
│            │                │                                    │
│  ┌─────────┴────────────────┴───────────────────────────────────┐
│  │              /volume1/docker (This Repo)                     │
│  │                                                              │
│  │  Config Files (_prefix)        App Data (no prefix)         │
│  │  ┌──────────────────┐         ┌──────────────────┐         │
│  │  │ _stack/          │         │ minio/           │         │
│  │  │   vaultwarden/   │         │   config/        │         │
│  │  │   wikijs/        │         │                  │         │
│  │  │                  │         │ vaultwarden/     │         │
│  │  │ _export/         │         │   config/        │         │
│  │  │   minio.syno.json│         │                  │         │
│  │  │   beets.syno.json│         │ beets/           │         │
│  │  │                  │         │   config/        │         │
│  │  │ docs/            │         │                  │         │
│  │  └──────────────────┘         └──────────────────┘         │
│  │  (version controlled)         (runtime, backed up)          │
│  └─────────────────────────────────────────────────────────────┘
│                                                                  │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │                    Shared Folders                          │  │
│  │  /volume1/Media    /volume1/Minio    /volume1/homes       │  │
│  └───────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
```

## Repository Structure

```
/volume1/docker/                    # Repository root (mounted on Synology)
│
├── .git/                           # Git repository data
├── .gitignore                      # Ignore patterns
├── .envrc                          # direnv configuration (dev machine)
│
├── AGENTS.md                       # AI agent guidelines
├── Justfile                        # Task runner commands
│
├── docs/                           # Documentation
│   ├── DESIGN.md                   # Design decisions
│   └── ARCHITECTURE.md             # This file
│
│ ─────────────────────────────────────────────────────────────
│  CONFIGURATION FILES (_prefix = not runtime mounted)
│ ─────────────────────────────────────────────────────────────
│
├── .sops.yaml                      # SOPS encryption config
├── config.env                      # Repository-wide settings
│                                   # LOCAL_DOMAIN, TZ, PUID, PGID, etc.
│
├── _infra/                         # Infrastructure services (deploy first)
│   │                               # Import via: CM → Project → Create → Open
│   ├── traefik/
│   │   ├── docker-compose.yml
│   │   ├── .env                    # Decrypted (gitignored)
│   │   ├── .env.enc                # Encrypted (committed)
│   │   ├── .env.example            # Template (committed)
│   │   └── traefik.env.reference   # Configuration template
│   └── dockhand/
│       └── docker-compose.yml
│
├── _stack/                         # Application stacks
│   │                               # Import via: CM → Project → Create → Open
│   ├── homarr/
│   │   └── docker-compose.yml      # With Traefik labels
│   ├── excalidraw/
│   │   ├── docker-compose.yml
│   │   └── .env
│   └── homarr/
│       ├── docker-compose.yml
│       └── .env
│
├── _export/                        # Synology JSON exports
│   │                               # Import via: CM → Container → Import
│   ├── minio.syno2.json
│   └── beets.syno.json
│
│ ─────────────────────────────────────────────────────────────
│  APPLICATION DATA (no prefix = runtime mounted into containers)
│ ─────────────────────────────────────────────────────────────
│
├── minio/                          # MinIO runtime data
│   └── config/                     # Mounted as /root/.minio
│       └── certs/
│
├── beets/                          # Beets runtime data (future)
│   └── config/                     # Mounted as /config
│
└── <app>/                          # Pattern for new apps
    └── config/
```

## Deployment Flow

```
┌─────────────────────────────────────────────────────────────────┐
│                     Deployment Methods                           │
└─────────────────────────────────────────────────────────────────┘

  METHOD A: Docker Compose Projects          METHOD B: JSON Import
  ─────────────────────────────────          ─────────────────────

  _stack/appname/                            _export/appname.syno.json
  └── docker-compose.yml                     
         │                                          │
         ▼                                          ▼
  ┌─────────────────────┐                   ┌─────────────────────┐
  │ ContainerManager    │                   │ ContainerManager    │
  │ → Project           │                   │ → Container         │
  │ → Create            │                   │ → Settings          │
  │ → Open folder       │                   │ → Import            │
  │ → Select _stack/app │                   │ → Select .json      │
  └──────────┬──────────┘                   └──────────┬──────────┘
             │                                         │
             └────────────────┬────────────────────────┘
                              │
                              ▼
                    ┌─────────────────────┐
                    │   Docker Engine     │
                    │   creates container │
                    └──────────┬──────────┘
                               │
                               ▼
                    ┌─────────────────────┐
                    │  Container runs     │
                    │  with volumes:      │
                    │                     │
                    │  /volume1/docker/   │
                    │    appname/config   │
                    │      ↓              │
                    │    /config          │
                    └─────────────────────┘
```

## Data Flow

```
┌─────────────────────────────────────────────────────────────────┐
│                      Git Repository                              │
│                   (GitHub/Gitea/Local)                           │
└──────────────────────────┬──────────────────────────────────────┘
                           │ git clone/pull
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│              /volume1/docker (Working Copy)                      │
│                                                                  │
│  ┌──────────────────┐              ┌──────────────────┐        │
│  │ _stack/, _export │              │  minio/, beets/  │        │
│  │ docs/, etc.      │              │  (app data)      │        │
│  │                  │              │                  │        │
│  │ IN GIT ✓         │              │ NOT IN GIT ✗     │        │
│  │ (configs)        │              │ (runtime data)   │        │
│  └────────┬─────────┘              └────────┬─────────┘        │
│           │                                 │                   │
│           │ User imports                    │ Containers mount  │
│           ▼                                 ▼                   │
│  ┌──────────────────────────────────────────────────────────┐  │
│  │                  ContainerManager                         │  │
│  │                                                           │  │
│  │  Reads configs from _stack/ or _export/                  │  │
│  │  Creates containers that mount data from appname/        │  │
│  └──────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
```

## Network Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    Synology NAS Network                          │
│                                                                  │
│  LAN: 192.168.88.0/24                                           │
│  Synology: 192.168.88.200                                       │
│  Domain: *.acme.lan (configurable)                              │
│                                                                  │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │                   docker0 bridge                           │  │
│  │                   172.17.0.0/16                            │  │
│  │                                                            │  │
│  │  ┌─────────┐  ┌─────────┐  ┌─────────┐                   │  │
│  │  │ minio   │  │ beets   │  │ etc...  │                   │  │
│  │  │ :9000   │  │ :8337   │  │         │                   │  │
│  │  │ :9001   │  │         │  │         │                   │  │
│  │  └─────────┘  └─────────┘  └─────────┘                   │  │
│  └───────────────────────────────────────────────────────────┘  │
│                                                                  │
│  Current: Direct Port Mappings                                  │
│    192.168.88.200:9000  → minio:9000   (API)                   │
│    192.168.88.200:9001  → minio:9001   (Console)               │
│    192.168.88.200:8337  → beets:8337   (Web UI)                │
│                                                                  │
│  Planned: Traefik Reverse Proxy (see TODO.md)                   │
│    minio.acme.lan  → minio:9000                                 │
│    beets.acme.lan  → beets:8337                                 │
│    *.acme.lan      → Traefik :80/:443                          │
└─────────────────────────────────────────────────────────────────┘
```

**Note**: `.lan` TLD used instead of `.local` (which is reserved for mDNS/Bonjour).

## Storage Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    Synology Volume                               │
│                    /volume1                                      │
│                                                                  │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │  /volume1/docker (This Repo)                              │  │
│  │                                                            │  │
│  │  Configs (_prefix)              Data (no prefix)          │  │
│  │  ┌──────────────┐              ┌──────────────┐          │  │
│  │  │ _stack/      │              │ minio/       │          │  │
│  │  │ _export/     │              │   config/    │◀─┐       │  │
│  │  │ docs/        │              │              │  │       │  │
│  │  │              │              │ beets/       │  │       │  │
│  │  │ (git tracked)│              │   config/    │  │       │  │
│  │  └──────────────┘              │ (gitignored) │  │       │  │
│  │                                └──────────────┘  │       │  │
│  └──────────────────────────────────────────────────┼───────┘  │
│                                                      │          │
│                                    Containers mount ─┘          │
│                                                                  │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │  /volume1/Media (Shared Folder)                           │  │
│  │  ┌────────┐  ┌────────┐  ┌────────┐                      │  │
│  │  │ music/ │◀─│ beets  │  │ photos/│                      │  │
│  │  └────────┘  │ mounts │  └────────┘                      │  │
│  │              └────────┘                                   │  │
│  └───────────────────────────────────────────────────────────┘  │
│                                                                  │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │  /volume1/Minio (Shared Folder - Object Storage Data)     │  │
│  │  ◀── minio container mounts as /data                      │  │
│  └───────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
```

## Current Inventory

### Configured (JSON Exports)

| Export | Image | Ports | Data Directory |
|--------|-------|-------|----------------|
| minio.syno2.json | minio/minio:latest | 9000, 9001 | `minio/config/` + `/volume1/Minio` |
| beets.syno.json | linuxserver/beets:latest | 8337 | `beets/` + `/volume1/Media/music` |

### Infrastructure (_infra/)

| Stack | Purpose | Status |
|-------|---------|--------|
| traefik | Reverse proxy, network creation | Ready |
| dockhand | Container orchestration UI | Ready |

### Application Stacks (_stack/)

| Stack | Purpose | Status |
|-------|---------|--------|
| excalidraw | Whiteboard/diagrams | Ready |
| homarr | Dashboard/homepage | Ready (with Traefik labels) |

## Operational Runbooks

### Deploy New Compose Stack

1. Create stack config: `just new-stack appname`
2. Edit `_stack/appname/docker-compose.yml`
3. Copy `.env.example` → `.env`, fill in secrets
4. Encrypt secrets: `just encrypt-secrets`
5. Create data directory: `just new-data appname`  
6. Validate: `just validate-stack appname`
7. **On Synology (SSH)**: `just decrypt-secrets`
8. **In DSM**: ContainerManager → Project → Create
9. Select path: `${DOCKER_DATA}/_stack/appname`
10. Review and start project

### Import JSON Container

1. **In DSM**: ContainerManager → Container
2. Settings (gear icon) → Import
3. Select `/volume1/docker/_export/appname.syno.json`
4. Review settings, adjust if needed
5. Start container

### Update Existing Stack

1. Edit compose file in `_stack/appname/`
2. Validate: `just validate-stack appname`
3. Commit changes to git
4. **In DSM**: ContainerManager → Project → appname → Action → Build

### Export Container to JSON

1. **In DSM**: ContainerManager → Container
2. Select container → Settings → Export
3. Save to `/volume1/docker/_export/appname.syno.json`
4. Commit to git

### Backup & Restore

**Backup**:
- Hyper Backup: Include `${DOCKER_DATA}/*/` (app data dirs)
- Git push: Configs in `_infra/`, `_stack/`, `_export/`, `docs/`
- Secrets: `.env.enc` files committed (encrypted)

**Restore**:
1. Clone repo to `${DOCKER_DATA}`
2. Decrypt secrets: `just decrypt-secrets`
3. Restore data dirs from Hyper Backup
4. Deploy infrastructure: `_infra/traefik/`, `_infra/dockhand/`
5. Import stacks/containers via ContainerManager UI
