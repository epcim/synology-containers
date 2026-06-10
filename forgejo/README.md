# Forgejo

Self-hosted Git service -- Gitea fork ([codeberg.org/forgejo/forgejo](https://codeberg.org/forgejo/forgejo)).

Deployed at the **root level** (Synology ContainerManager), not under `_stacks/`,
because Dockhand and other GitOps tooling depend on a running Git server to pull
stack definitions. This avoids the chicken-and-egg problem.

## URL

| | URL |
|--|-----|
| **Web UI** | `https://forgejo.${LOCAL_DOMAIN}` |
| **SSH** | `ssh://git@forgejo.${LOCAL_DOMAIN}:2222` |

## Deployment

Deployed via **Synology ContainerManager** (DSM -> ContainerManager -> Project -> Create, path: `/docker/forgejo`).

### Services

| Service | Image | Purpose |
|---------|-------|---------|
| `forgejo` | `codeberg.org/forgejo/forgejo:14` | Git server |
| `forgejo-db` | `postgres:16-alpine` | PostgreSQL database |

### Environment Variables (`.env` defaults)

| Variable | Default | Description |
|----------|---------|-------------|
| `LOCAL_DOMAIN` | *(from config.env)* | Shared -- routing domain |
| `TZ` | `Europe/Prague` | Shared -- timezone |
| `PUID` | `1026` | Synology user ID (mapped to `git` user inside container) |
| `PGID` | `100` | Synology group ID |
| `FORGEJO_DB_NAME` | `forgejo` | PostgreSQL database name |
| `FORGEJO_DB_USER` | `forgejo` | PostgreSQL user |
| `FORGEJO_SSH_PORT` | `2222` | Host SSH port mapped to container port 22 |
| `FORGEJO_DISABLE_REGISTRATION` | `true` | Block public sign-ups |
| `FORGEJO_REQUIRE_SIGNIN` | `false` | Require login to browse repos |
| `FORGEJO_PACKAGES_ENABLED` | `true` | Enable built-in container/package registry |
| `FORGEJO_ACTIONS_ENABLED` | `true` | Enable Forgejo Actions (CI/CD) |

### Secrets (`.env.secrets`)

Created manually on the NAS, never committed to git. The file must exist
(even if empty) because `env_file:` in the compose file is not optional on
Synology ContainerManager.

```bash
# On the NAS (one-time setup)
cat > /volume1/docker/forgejo/.env.secrets <<EOF
FORGEJO_DB_PASSWORD=<your-password>
EOF
chmod 600 /volume1/docker/forgejo/.env.secrets
```

| Variable | Description | Generate with |
|----------|-------------|---------------|
| `FORGEJO_DB_PASSWORD` | PostgreSQL password | `openssl rand -base64 32` |

Forgejo also generates its own internal secrets (`SECRET_KEY`, `INTERNAL_TOKEN`,
`JWT_SECRET`) automatically on first start and stores them in
`/data/gitea/conf/app.ini`.

## Volumes

| Volume | Container Path | Purpose |
|--------|---------------|---------|
| `forgejo-data` (named) | `/data` | Repositories, config, LFS, avatars |
| `forgejo-db` (named) | `/var/lib/postgresql/data` | PostgreSQL data |

**Note**: Synology ContainerManager prefixes volume names with the project name.
The actual Docker volume name is `forgejo_forgejo-data` (not `forgejo-data`).
When accessing volumes directly (e.g., via `docker run -v`), use the full name:

```bash
docker run --rm -v forgejo_forgejo-data:/data alpine ls /data/git/repositories/
```

## Networks

| Network | Purpose |
|---------|---------|
| `traefik_proxy` (external) | Reverse proxy access for web UI |
| `forgejo_internal` (bridge) | Internal: Forgejo <-> PostgreSQL |

## DNS + Reverse Proxy

1. DSM reverse proxy: `forgejo.${LOCAL_DOMAIN}:443` -> `localhost:9980`
2. DNS: `forgejo.${LOCAL_DOMAIN}` -> `${NAS_IP}`
3. SSH is exposed directly on port `2222` (not through Traefik)

## First-Time Setup

1. Create `.env.secrets` on the NAS (see Secrets section above)
2. Start via ContainerManager (path: `/docker/forgejo`)
3. Forgejo shows an install wizard -- most settings are pre-configured via
   environment variables. Verify and click **Install**.
4. Create the admin account:

```bash
just forgejo create-admin admin admin@example.com
# or directly:
docker exec -u git forgejo forgejo admin user create \
  --username admin --password '<password>' --email 'admin@example.com' --admin
```

## Justfile Commands

```bash
just forgejo create-admin [USER] [EMAIL]  # Create admin (interactive password)
just forgejo users                        # List all users
just forgejo version                      # Show Forgejo version
just forgejo backup                       # Dump to zip (repos + DB + config)
just forgejo restore <file>               # Restore from SQLite dump zip
```

## Common Operations

### List users

```bash
docker exec -u git forgejo forgejo admin user list
```

### Reset a user password

```bash
docker exec -u git forgejo forgejo admin user change-password \
  --username <username> --password '<new-password>'
```

### Regenerate SSH authorized_keys

After adding or removing SSH keys via the web UI:

```bash
docker exec -u git forgejo forgejo admin regenerate keys
```

### Regenerate git hooks

After migration or if hooks are broken:

```bash
docker exec -u git forgejo forgejo admin regenerate hooks
```

### Access PostgreSQL directly

```bash
docker exec -it forgejo-db psql -U forgejo -d forgejo
```

---

## Container Registry

Forgejo includes a built-in OCI-compatible container registry. Images are
pushed/pulled using `forgejo.${LOCAL_DOMAIN}` as the registry hostname.
Data is stored in the `forgejo-data` volume at `/data/gitea/packages`.

### Login

```bash
docker login forgejo.example.familyds.net
# Username: your Forgejo username
# Password: a personal access token (not your password)
```

Create a token at: Forgejo -> Settings -> Applications -> Generate New Token.
Required scopes: `package:read` and `package:write`.

### Push an image

```bash
# Tag for the Forgejo registry
docker tag myapp:latest forgejo.example.familyds.net/<owner>/myapp:latest

# Push
docker push forgejo.example.familyds.net/<owner>/myapp:latest
```

### Pull an image

```bash
docker pull forgejo.example.familyds.net/<owner>/myapp:latest
```

### Use in compose.yaml

```yaml
services:
  myapp:
    image: forgejo.example.familyds.net/<owner>/myapp:latest
```

### Storage

Registry data is stored at `/data/gitea/packages` inside the `forgejo-data`
volume. Check usage:

```bash
docker exec forgejo du -sh /data/gitea/packages
```

### Visibility

Packages are visible under each repository or user/organization:
`https://forgejo.example.familyds.net/<owner>/-/packages`

---

## Forgejo Actions (CI/CD)

Forgejo Actions is compatible with GitHub Actions workflows. It requires
external **runners** that connect to Forgejo, pick up jobs, and execute them.

### Architecture

```
Forgejo server (this stack)
    |
    |  HTTPS polling
    v
Forgejo Runner (external)
    |
    v
Docker-in-Docker or host Docker
    |
    v
Workflow containers
```

Runners can be deployed anywhere with network access to Forgejo: on the NAS
itself, another machine, or in Kubernetes.

### Register a runner

1. Get a registration token from Forgejo:
   - **Instance-wide**: Site Administration -> Actions -> Runners -> Create new runner
   - **Per-repo**: Repo -> Settings -> Actions -> Runners -> Create new runner
   - **Per-org**: Org Settings -> Actions -> Runners -> Create new runner

2. Or via CLI:
   ```bash
   docker exec -u git forgejo forgejo admin runner generate-token --scope <owner/repo>
   ```

### Deploy a runner on the NAS

Create a `forgejo-runner/` stack (or add to an existing compose):

```yaml
services:
  forgejo-runner:
    # renovate: datasource=docker depName=codeberg.org/forgejo/runner
    image: codeberg.org/forgejo/runner:6
    container_name: forgejo-runner
    restart: unless-stopped
    environment:
      - FORGEJO_URL=https://forgejo.example.familyds.net
      - RUNNER_TOKEN=<registration-token>
      - RUNNER_NAME=nas-runner
      - RUNNER_LABELS=docker:docker://node:20,ubuntu-latest:docker://ubuntu:22.04
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - forgejo-runner-data:/data
    networks:
      - traefik_proxy

volumes:
  forgejo-runner-data:

networks:
  traefik_proxy:
    external: true
```

### Deploy a runner on an external machine

```bash
# Pull the runner image
docker pull codeberg.org/forgejo/runner:6

# Register (interactive, one-time)
docker run --rm -it \
  -v forgejo-runner-data:/data \
  codeberg.org/forgejo/runner:6 \
  forgejo-runner register \
    --instance https://forgejo.example.familyds.net \
    --token <registration-token> \
    --name external-runner \
    --labels 'docker:docker://node:20,ubuntu-latest:docker://ubuntu:22.04'

# Run
docker run -d \
  --name forgejo-runner \
  --restart unless-stopped \
  -v forgejo-runner-data:/data \
  -v /var/run/docker.sock:/var/run/docker.sock \
  codeberg.org/forgejo/runner:6 \
  forgejo-runner daemon
```

### Example workflow

Create `.forgejo/workflows/ci.yaml` in a repository:

```yaml
on: [push]

jobs:
  build:
    runs-on: docker
    steps:
      - uses: actions/checkout@v4
      - run: echo "Hello from Forgejo Actions"
```

### Runner labels

Labels determine which runner picks up a job. The `runs-on` field in the
workflow must match a runner's label.

| Label | Container | Use case |
|-------|-----------|----------|
| `docker` | `node:20` | Default Node.js environment |
| `ubuntu-latest` | `ubuntu:22.04` | General-purpose Ubuntu |
| `self-hosted` | Host directly | No container isolation (not recommended) |

### Verify runners

```bash
# List registered runners
docker exec -u git forgejo forgejo admin runner list

# Check in UI
# Site Administration -> Actions -> Runners
```

---

## Migration Guide: Gitea (PostgreSQL) -> Forgejo (Synology)

Tested procedure for migrating a Gitea instance with PostgreSQL (e.g., from
Kubernetes) to Forgejo on Synology NAS. Preserves all data: users, repos,
organizations, issues, PRs, webhooks.

### Prerequisites

- Gitea dump (`.tar.gz` or `.zip` from `gitea dump`)
- SSH access to the Synology NAS
- Forgejo stack deployed but can be freshly started

### Dump contents

A `gitea dump` produces an archive containing:

```
app.ini          # Gitea configuration
gitea-db.sql     # Database dump (PostgreSQL or SQLite SQL)
repos/           # Bare git repositories (org/repo.git)
data/            # Avatars, LFS, attachments, SSH keys, etc.
```

### Step 1: Dump and transfer

```bash
# On k8s (or wherever Gitea runs)
kubectl -n <namespace> exec deploy/gitea -- gitea dump --type tar.gz --file /tmp/gitea-dump.tar.gz
kubectl -n <namespace> cp <gitea-pod>:/tmp/gitea-dump.tar.gz ./gitea-dump.tar.gz

# Transfer to NAS
scp gitea-dump.tar.gz admin@<NAS_IP>:/volume1/docker/forgejo/backup/
```

### Step 2: Extract the dump on the NAS

```bash
ssh admin@<NAS_IP>
cd /volume1/docker/forgejo/backup
mkdir -p restore && cd restore
tar xzf ../gitea-dump.tar.gz
ls -la
# Should show: app.ini  gitea-db.sql  repos/  data/
```

### Step 3: Start the stack fresh

Start via ContainerManager. Both `forgejo` and `forgejo-db` will start.
Forgejo will auto-initialize an empty database -- this is expected, we'll
replace it.

### Step 4: Import the PostgreSQL dump

```bash
# Stop Forgejo (keep DB running)
docker stop forgejo

# Start DB if ContainerManager stopped it too
docker start forgejo-db

# Drop the auto-initialized DB, create fresh, import dump
# IMPORTANT: connect to -d postgres (maintenance DB) to drop forgejo
docker exec -i forgejo-db psql -U forgejo -d postgres -c "DROP DATABASE forgejo;"
docker exec -i forgejo-db psql -U forgejo -d postgres -c "CREATE DATABASE forgejo OWNER forgejo;"
docker exec -i forgejo-db psql -U forgejo -d forgejo < /volume1/docker/forgejo/backup/restore/gitea-db.sql
```

Verify tables were imported:

```bash
docker exec -i forgejo-db psql -U forgejo -d forgejo -c "\dt" | head -20
```

### Step 5: Copy repos and data into the volume

Synology ContainerManager prefixes volume names with the project name. Use
the full volume name (`forgejo_forgejo-data`, not `forgejo-data`):

```bash
# Check actual volume name
docker inspect forgejo --format '{{range .Mounts}}{{.Name}}{{end}}'

# Copy repositories
docker run --rm \
  -v forgejo_forgejo-data:/data \
  -v /volume1/docker/forgejo/backup/restore/repos:/restore:ro \
  alpine sh -c '
    mkdir -p /data/git/repositories
    cp -a /restore/. /data/git/repositories/
  '

# Copy data (avatars, LFS, attachments, etc.)
# Do this BEFORE repos if both contain /data/git/ to avoid overwriting
docker run --rm \
  -v forgejo_forgejo-data:/data \
  -v /volume1/docker/forgejo/backup/restore/data:/restore:ro \
  alpine sh -c '
    cp -a /restore/. /data/
  '

# If data/ overwrote the repos, re-copy repos:
docker run --rm \
  -v forgejo_forgejo-data:/data \
  -v /volume1/docker/forgejo/backup/restore/repos:/restore:ro \
  alpine sh -c '
    mkdir -p /data/git/repositories
    cp -a /restore/. /data/git/repositories/
  '
```

### Step 6: Fix ownership

Forgejo runs as `git` user inside the container. Check the UID:

```bash
docker exec forgejo id git
# e.g.: uid=1026(git) gid=100(users)
```

Set ownership to match (substitute your UID/GID):

```bash
docker run --rm \
  -v forgejo_forgejo-data:/data \
  alpine sh -c 'chown -R 1026:100 /data/git /data/gitea'
```

### Step 7: Clean up old SSH keys

The old `authorized_keys` from Gitea has SSH keys that don't match the new
database. Forgejo 14 refuses to start if it finds unexpected keys:

```bash
docker run --rm \
  -v forgejo_forgejo-data:/data \
  alpine rm -f /data/git/.ssh/authorized_keys
```

### Step 8: Start Forgejo and regenerate

```bash
docker start forgejo

# Wait for startup, then regenerate hooks and keys
docker exec -u git forgejo forgejo admin regenerate hooks
docker exec -u git forgejo forgejo admin regenerate keys
```

### Step 9: Verify

```bash
# List users (should show migrated accounts)
docker exec -u git forgejo forgejo admin user list

# Check web UI
curl -sI https://forgejo.<your-LOCAL_DOMAIN>

# Test SSH
ssh -T -p 2222 git@forgejo.<your-LOCAL_DOMAIN>

# Test clone
git clone ssh://git@forgejo.<your-LOCAL_DOMAIN>:2222/<owner>/<repo>.git /tmp/test
```

### Step 10: Update git remotes

On every development machine:

```bash
git remote set-url origin ssh://git@forgejo.<your-LOCAL_DOMAIN>:2222/<owner>/<repo>.git
# or HTTPS:
git remote set-url origin https://forgejo.<your-LOCAL_DOMAIN>/<owner>/<repo>.git
```

### Post-migration notes

- **Avatar warnings** (`Unable to find avatars ...`) are harmless -- old avatars
  may be at a different path. Users can re-upload via profile settings.
- **Table column warnings** (`Table repository has column num_issues but struct
  has not related field`) are expected when importing from an older Gitea
  version. Forgejo ignores unused columns.
- **authorized_keys warnings** clear up after running `regenerate keys`.

### Post-migration checklist

- [ ] All repositories accessible in web UI
- [ ] SSH clone works
- [ ] HTTPS clone works
- [ ] Webhook deliveries (re-create if URLs changed)
- [ ] Update CI/CD pipelines pointing to old Gitea URL
- [ ] Update Dockhand/Komodo git source URLs
- [ ] Decommission old Gitea instance

### Rollback

The original Gitea instance is untouched:

```bash
# Stop Forgejo
docker compose -f forgejo/docker-compose.yml down

# Wipe volumes if needed
docker volume rm forgejo_forgejo-data forgejo_forgejo-db

# Scale old Gitea back up
kubectl -n <namespace> scale deploy/gitea --replicas=1
```

---

## Backup and Restore

### Backup

Uses Forgejo's built-in `dump` command (works with named volumes):

```bash
just forgejo backup
# Creates: forgejo-backup-YYYYMMDD-HHMMSS.zip
```

The dump includes repositories, database, config, and LFS objects.

### Restore (SQLite dumps only)

```bash
just forgejo restore forgejo-backup-20260420-120000.zip
```

This recipe handles SQLite dumps produced by `forgejo dump`. For PostgreSQL
dumps, follow the Migration Guide above.
