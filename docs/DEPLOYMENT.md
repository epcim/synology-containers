# Deployment Guide - Synology ContainerManager

## Two Deployment Methods

This repository supports two deployment methods:

| Method | Use For | Volume Paths | Managed By |
|--------|---------|--------------|------------|
| **Synology ContainerManager** | Infrastructure (traefik, dockhand, komodo) | `${DOCKER_DATA}/app/data:/data` | DSM UI |
| **Dockhand** | Application stacks (`_stacks/`) | `./data:/data` (relative) | Dockhand UI |

## Prerequisites

1. Synology DSM 7.3+ with ContainerManager package installed
2. This repo cloned to `/volume1/docker` (or your `DOCKER_DATA` path)
3. SSH access to Synology for secrets decryption and image pulls
4. DNS configured to point `*.${LOCAL_DOMAIN}` to NAS IP
5. Firewall ports open (see below)

## Firewall Configuration

Open these ports in DSM firewall (Control Panel → Security → Firewall):

| Port | Service | Required |
|------|---------|----------|
| 9980 | Traefik HTTP | Yes |
| 9943 | Traefik HTTPS | Optional |
| 3080 | Dockhand (direct) | Optional |

**DSM Firewall Steps:**

1. Control Panel → Security → Firewall
2. Edit Rules → Create
3. Ports: Custom, enter `9980,9943,3080`
4. Source IP: Select your LAN (e.g., `192.168.88.0/24` or `10.10.2.0/24`)
5. Action: Allow
6. Apply

## Pull Images from ghcr.io (SSH Required)

ContainerManager only supports Docker Hub registry. For ghcr.io images, pull manually via SSH:

```bash
ssh admin@<NAS_IP>
sudo -i

# Login to GitHub Container Registry (one-time)
# Create PAT at: GitHub → Settings → Developer settings → Personal access tokens
# Token needs: read:packages scope
echo "YOUR_GITHUB_PAT" | docker login ghcr.io -u YOUR_GITHUB_USERNAME --password-stdin

# Pull required images
docker pull ghcr.io/dockhand-io/dockhand:latest
docker pull ghcr.io/homarr-labs/homarr:v1.48.0
docker pull ghcr.io/requarks/wiki:2
```

After pulling, images appear in ContainerManager → Image and can be used in Projects.

## Deployment Order

**Config → Networks → Infrastructure → Applications:**

0. **Shared Config** - Set up `config.env` and run `just sync-env` first!
1. `networking.yml` - Creates Docker networks (run once via SSH)
2. `traefik/` - Reverse proxy and routing (Synology CM)
3. `dockhand/` - Container management UI (Synology CM)
4. `_stacks/*` - Application stacks (via Dockhand)

## Step-by-Step: Deploy a Compose Stack (Project)

### 0. Configure Shared Environment (config.env)

Before bootstrapping networks or deploying any stacks, you must define and sync your environment settings:

1. **Edit `config.env`**: Open `config.env` at the repository root and update your shared settings (e.g., `LOCAL_DOMAIN`, `NAS_IP`, `PUID`, `PGID`, etc.).
2. **Sync Environment Variables**: Run `just sync-env` to propagate `config.env` changes into all stacks' `.env` files:
   ```bash
   just sync-env
   ```

### 1. Bootstrap Networks (SSH - One Time)

```bash
ssh admin@192.168.88.200
cd /volume1/docker

# Create all Docker networks
just bootstrap-networks

# Verify networks exist
docker network ls | grep -E "traefik_proxy|net_"
```

Networks will now appear in ContainerManager → Network.

### 2. Prepare Secrets (SSH)

```bash
# Still in /volume1/docker

# Decrypt all secrets (requires AGE key on Synology)
just decrypt-secrets

# Or manually for one stack:
sops -d _stack/excalidraw/.env.enc > _stack/excalidraw/.env
```

### 3. Open ContainerManager

DSM → Main Menu → **Container Manager**

### 4. Create Project

1. Click **Project** in left sidebar
2. Click **Create** button
3. Fill in the form:

| Field | Value | Example |
|-------|-------|---------|
| **Project name** | Stack folder name | `traefik` |
| **Path** | Click "Set path" → Browse | `/docker/_infra/traefik` |
| **Source** | Select "Use existing docker-compose.yml" | (auto-detected) |

4. Click **Next**

### 5. Review & Configure

- ContainerManager shows the parsed compose file
- Verify environment variables are loaded from `.env`
- Check volume paths resolve correctly
- Click **Next**

### 6. Web Portal Settings (Optional)

- Skip unless you want DSM web portal shortcuts
- Click **Next**

### 7. Summary & Deploy

- Review summary
- Click **Done** to create and start the project

## Step-by-Step: Import JSON Container

For single containers defined in `_export/*.syno.json`:

### 1. Open ContainerManager

DSM → Main Menu → **Container Manager**

### 2. Import Container

1. Click **Container** in left sidebar
2. Click **Settings** (gear icon) → **Import**
3. Browse to `/docker/_export/`
4. Select the `.syno.json` file (e.g., `minio.syno.json`)
5. Click **Select**

### 3. Review & Start

- Review container settings
- Adjust if needed (ports, volumes)
- Click **OK** to create
- Start the container

## Deployment Checklist

### Networks (SSH - One Time)

```
[ ] 0. Bootstrap Networks
    - SSH: cd /volume1/docker && just bootstrap-networks
    - Verify: docker network ls | grep traefik_proxy
    - Verify: ContainerManager → Network shows all 4 networks
```

### Infrastructure (Synology ContainerManager)

> [!IMPORTANT]
> **Synology SSL / Certificate Prerequisite**: Before bootstrapping Dockhand (Step 5+), you **must** configure your SSL certificates in Synology DSM (`Control Panel` → `Security` → `Certificates`). Assign a valid/trusted certificate (such as a Let's Encrypt wildcard) to your `forgejo.LOCAL_DOMAIN` routing and ensure port `443` is exposed. Since Dockhand runs as a Docker container, it relies on standard HTTPS to pull stacks from your local Forgejo instance; if port `443` is not exposed or the certificate is invalid, bootstrap will fail.

```
[ ] 1. Traefik
    - Decrypt: just secrets-decrypt
    - CM → Project → Create → /docker/traefik
    - Verify: http://traefik.justworks.familyds.net:9980/dashboard/

[ ] 2. Dockhand
    - CM → Project → Create → /docker/dockhand
    - **Important**: See [dockhand/README.md](../dockhand/README.md) for volume configuration and critical `.encryption_key` migration instructions.
    - Verify: http://dockhand.justworks.familyds.net:9980

[ ] 3. Homarr (optional)
    - CM → Project → Create → /docker/homarr
    - Verify: http://homarr.justworks.familyds.net:9980

[ ] 4. Vaultwarden (optional, or use Dockhand version)
    - CM → Project → Create → /docker/vaultwarden
    - Verify: http://vaultwarden.justworks.familyds.net:9980
```

### Applications (via Dockhand)

See "Adding Stacks to Dockhand" section below.

```
[ ] 5. Excalidraw
    - Dockhand → Add Stack → /volume1/docker/_stacks/excalidraw
    - Verify: http://excalidraw.justworks.familyds.net:9980

[ ] 6. Vaultwarden (Dockhand version)
    - Dockhand → Add Stack → /volume1/docker/_stacks/vaultwarden
    - Verify: http://vaultwarden.justworks.familyds.net:9980

[ ] 7. Wiki.js
    - Dockhand → Add Stack → /volume1/docker/_stacks/wikijs
    - Verify: http://wiki.justworks.familyds.net:9980

[ ] 8. Docusaurus
    - Dockhand → Add Stack → /volume1/docker/_stacks/docusaurus
    - **External Wiki Bind-Mount**: To map custom wiki/markdown folders on your Synology NAS as the docs source, bind-mount them directly inside the stack's `compose.yaml`.
    - **Multiple Folders Support**: If you have multiple distinct directories on your NAS (e.g., general notes, network logs, and dev wiki), map each of them to its own sub-folder inside the container's `/app/docs/` directory. Docusaurus will automatically parse and organize them into corresponding categories!
      ```yaml
      volumes:
        # 1. Mount the main docusaurus configuration, src, package.json, etc.
        - /volume1/docker/_stacks/docusaurus:/app
        
        # 2. BIND-MOUNTS: Map separate NAS paths to dedicated sub-folders in docs/
        - /volume1/other-share/wiki-general:/app/docs/general
        - /volume1/other-share/wiki-network:/app/docs/network
        - /volume1/other-share/wiki-dev:/app/docs/dev
        
        # 3. Anonymous volume to protect container node_modules
        - /app/node_modules
      ```
    - Verify: http://docs.justworks.familyds.net:9980
```

### Legacy Containers (_export/)

```
[ ] MinIO
    - CM → Container → Settings → Import → minio.syno.json
    - Verify: http://${NAS_IP}:9001

[ ] Beets
    - CM → Container → Settings → Import → beets.syno.json
    - Verify: http://${NAS_IP}:8337
```

## Troubleshooting

### "Environment variable not found"

Ensure `.env` file exists in the stack directory:
```bash
ls -la /volume1/docker/_stack/appname/.env
# If missing, decrypt:
just decrypt-secrets
```

### "Network not found"

Bootstrap networks first:
```bash
ssh admin@<NAS_IP>
cd /volume1/docker
just bootstrap-networks

# Verify networks exist
docker network ls | grep -E "traefik_proxy|net_isolated|net_internet|net_lan"
```

### Container won't start

Check logs in ContainerManager:
1. Click on the container/project
2. Click **Logs** tab
3. Look for error messages

Or via SSH:
```bash
docker logs <container_name>
```

### Permission denied on volumes

Verify PUID/PGID match your Synology user:
```bash
id $USER
# Update config.env and .env files if needed
```

### Synology ContainerManager doesn't reload compose changes

Synology CM caches the compose config. After editing `docker-compose.yml` or `.env`:

**Option 1: SSH workaround (recommended)**
```bash
cd /volume1/docker/appname
docker compose down
docker compose up -d
```

**Option 2: Via ContainerManager UI**
1. Stop the project
2. Action → Clear
3. Action → Build

**Option 3: Delete and recreate**
1. Stop and delete the project (data in volumes is preserved)
2. Create project again with same path

## Adding Stacks to Dockhand

Dockhand can manage stacks from `_stacks/` directory. There are two approaches:

### Option A: Local Path (Recommended)

Add stacks using local filesystem path. Relative volume paths (`./data`) resolve correctly.

1. Open Dockhand UI
2. Click **Add Stack**
3. Select **Local Path**
4. Enter path: `/volume1/docker/_stacks/wikijs`
5. Deploy

**Pros**: Simple, paths work correctly, data stays in `_stacks/appname/`
**Cons**: Must create directories manually if they don't exist

```bash
# Create data directories before deploying
mkdir -p /volume1/docker/_stacks/wikijs/data
mkdir -p /volume1/docker/_stacks/wikijs/db
```

### Option B: Git Repository

Add stacks from git repository. Dockhand clones to its data directory.

1. Open Dockhand UI
2. Click **Add Stack**
3. Select **Git**
4. Enter repo URL and path to compose file
5. Deploy

**Pros**: GitOps workflow, auto-sync on push
**Cons**: Relative paths resolve to Dockhand's data dir, need `HOST_DATA_DIR` configured

With this approach, `./data` resolves to `/volume1/docker/dockhand/data/stacks/<cluster>/<stack>/data`.

Ensure directories exist:
```bash
mkdir -p /volume1/docker/dockhand/data/stacks/Local/wikijs/data
mkdir -p /volume1/docker/dockhand/data/stacks/Local/wikijs/db
```

### Path Resolution Summary

| Add Method | `./data` resolves to |
|------------|---------------------|
| Local Path `/volume1/docker/_stacks/wikijs` | `/volume1/docker/_stacks/wikijs/data` |
| Git clone | `/volume1/docker/dockhand/data/stacks/Local/wikijs/data` |

**Recommendation**: Use **Local Path** for simplicity. Data lives alongside compose files in `_stacks/`.

## Updating Stacks

### Via ContainerManager

1. Project → Select project → **Action** → **Build**
2. This rebuilds with latest compose file

### Via SSH

```bash
cd /volume1/docker/_stack/appname
docker compose pull
docker compose up -d
```

## Stopping/Removing

### Synology ContainerManager

**Stop Project**: Project → Select → **Action** → **Stop**

**Remove Project**: Project → Select → **Action** → **Delete**
- Choose whether to delete volumes (data)

### Dockhand

**Stop Stack**: Stacks → Select → Stop

**Remove Stack**: Stacks → Select → Delete
- Data in `_stacks/appname/` is preserved unless manually deleted

## Open Issues / Known Limitations

1. **Synology CM caches compose config** - Use SSH `docker compose down/up` to reload changes
2. **Dockhand git clone path resolution** - Relative paths resolve to Dockhand's data dir, not repo location. Use Local Path method instead.
3. **Homarr requires 64-char hex key** - Generate with `openssl rand -hex 32`

## Securing Stacks with Traefik Basic Auth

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

You can add an extra layer of protection to your web dashboards (like Dockhand, Komodo, or any application stack) using Traefik's Basic Auth middleware.

### Step 1: Create a Hashed Password

Use `htpasswd` (or an online generator) to create a hashed password. For example, using bcrypt:

```bash
htpasswd -nB admin
# Output: admin:$2y$05$R9Z957zN5a... (example)
```

### Step 2: Configure Secrets

To keep credentials out of Git, store them inside your decrypted `.env.secrets` file:

1. Edit or create `<stack>/.secrets.env` (e.g. `dockhand/.secrets.env`):
   ```ini
   # IMPORTANT: Any '$' inside the hash must be escaped as '$$' for Docker Compose
   DOCKHAND_BASIC_AUTH_USERS="admin:$$2y$$05$$R9Z957zN5a..."
   ```
2. Decrypt it to `.env.secrets` using the task runner:
   ```bash
   just secrets-decrypt
   ```

### Step 3: Enable in Docker Compose

Update the stack's compose file to load the `.env.secrets` file and register the Traefik middleware labels:

```yaml
services:
  myapp:
    # ...
    env_file:
      - .env.secrets
    # ...
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.myapp.rule=Host(`myapp.${LOCAL_DOMAIN}`)"
      - "traefik.http.routers.myapp.entrypoints=web"
      
      # Enable Basic Auth Middleware
      - "traefik.http.routers.myapp.middlewares=myapp-auth"
      - "traefik.http.middlewares.myapp-auth.basicauth.users=${DOCKHAND_BASIC_AUTH_USERS}"
```

> [!CAUTION]
> **Synology UI Variable Resolution Limitation**
>
> When using variables inside labels (e.g., `${DOCKHAND_BASIC_AUTH_USERS}`), Docker Compose **must** resolve the variable at the exact moment it creates the container.
>
> However, the **Synology ContainerManager UI** automatically looks *only* at the standard `.env` file in the project directory when resolving label variables. It **cannot** see variables stored in `.env.secrets` when creating containers via the UI.
>
> To resolve this, choose one of the following two deployment methods:
>
> #### Approach A: Hardcode the Hash in Labels (Highly Recommended & Simplest)
> Since bcrypt/MD5 hashes are cryptographically secure, it is standard practice in GitOps to write the hash directly into the `docker-compose.yml` file's labels. This requires no `.env` files or variables and **works perfectly inside the Synology ContainerManager UI**:
> ```yaml
>     labels:
>       # ...
>       - "traefik.http.routers.myapp.middlewares=myapp-auth"
>       - "traefik.http.middlewares.myapp-auth.basicauth.users=admin:$$2y$$05$$R9Z957zN5a..."
> ```
> *(Remember to double all `$` symbols inside the hash to `$$` for Docker Compose)*
>
> #### Approach B: Deploy via SSH Command Line
> If you want to keep the hash strictly inside `.env.secrets` and use the `${DOCKHAND_BASIC_AUTH_USERS}` variable, you **cannot** use the Synology UI to deploy. You must deploy via SSH so you can pass both environment files explicitly to the compose parser:
> ```bash
> ssh admin@<NAS_IP>
> cd /volume1/docker/myapp
> 
> # Deploy passing both environment files
> docker compose --env-file .env --env-file .env.secrets up -d
> ```


