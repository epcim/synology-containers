# TODO - Synology ContainerManager Repository

## Service Exposure Strategy

### Problem
Services running in Docker containers need to be exposed to the network. Current approach uses direct port mappings (e.g., `192.168.88.200:9000` for MinIO), which:
- Requires remembering port numbers
- No SSL/TLS termination
- No unified access control
- Port conflicts as services grow

### Proposed Solution: Traefik Reverse Proxy

Use Traefik as a central reverse proxy to:
- Route by hostname (e.g., `minio.nas.local`, `wiki.nas.local`)
- Automatic HTTPS with Let's Encrypt
- Centralized authentication
- Single entry point (ports 80/443)

### Reference Artifacts
- Repository config: `config.env` (defines `LOCAL_DOMAIN=stdl.lan`)
- Traefik env template: `_infra/traefik/traefik.env.reference`
- Homarr stack with Traefik labels: `_stack/homarr/docker-compose.yml` (working example)

### Tasks

- [x] **Design: Network topology with Traefik**
  - Created `docs/NETWORKING.md`
  - Defined 3 isolation modes: isolated, internet, lan
  - DNS strategy: `*.stdl.lan` → NAS IP

- [x] **Implement: Traefik stack**
  - Created `_infra/traefik/docker-compose.yml`
  - Networks: traefik_proxy, net_isolated, net_internet, net_lan
  - Certs at `/volume1/docker/traefik/certs`

- [x] **Implement: Dockhand stack**
  - Created `_infra/dockhand/docker-compose.yml`
  - Accessible at `dockhand.${LOCAL_DOMAIN}`

- [ ] **Implement: Service labels**
  - Add Traefik labels to existing services (minio, beets)
  - Document label patterns in AGENTS.md
  - Create examples for common routing scenarios

- [ ] **Security: Dashboard access**
  - Disable insecure API for production
  - Configure authentication middleware
  - Consider Docker socket proxy for security

- [ ] **Create data directories**
  - `/volume1/docker/traefik/certs`
  - `/volume1/docker/dockhand/data`

- [ ] **Test deployment**
  - Deploy Traefik first
  - Deploy Dockhand
  - Verify network isolation works

### Key Configuration Decisions Needed

1. **Domain strategy**:
   - **Selected**: `*.stdl.lan` (configurable via `LOCAL_DOMAIN` env var)
   - Note: `.lan` preferred over `.local` (`.local` reserved for mDNS/Bonjour)
   - Requires local DNS (Pi-hole, router DNS, or `/etc/hosts`)

2. **TLS strategy**:
   - Option A: Let's Encrypt (requires public DNS challenge or HTTP challenge)
   - Option B: Self-signed CA (requires CA trust on clients)
   - Option C: No TLS for LAN-only services

3. **Network mode**:
   - Option A: Shared Docker network (`traefik_proxy`)
   - Option B: Host network for Traefik (simpler but less isolated)

### Architecture Preview

```
                    LAN (192.168.88.0/24)
                         │
                         ▼
              ┌──────────────────┐
              │     Traefik      │
              │ 192.168.88.200   │
              │   :80 / :443     │
              │                  │
              │  *.stdl.lan      │
              └────────┬─────────┘
                       │
       ┌───────────────┼───────────────┐
       │               │               │
       ▼               ▼               ▼
┌─────────────┐ ┌─────────────┐ ┌─────────────┐
│   MinIO     │ │   Wiki.js   │ │   Beets     │
│ minio.     │ │  wiki.      │ │  beets.     │
│ stdl.lan    │ │  stdl.lan   │ │  stdl.lan   │
└─────────────┘ └─────────────┘ └─────────────┘
```

**DNS Setup Required**: Point `*.stdl.lan` → `192.168.88.200`

### Notes from Reference Files

**From `traefik.env.reference`:**
- `TRAEFIK_DOCKER_NETWORK=komodo_stacks` → Change to our network name
- `TRAEFIK_ACME_EMAIL` → Set real email
- `TRAEFIK_ACME_CA_SERVER` → Use staging first, then production
- `TRAEFIK_CERTS_DIR` → Map to `/volume1/docker/traefik/certs`
- `TRAEFIK_EXPOSED_BY_DEFAULT=false` → Keep this, explicit is better

**From `homarr/docker-compose.yml` (working Traefik labels pattern):**
```yaml
labels:
  traefik.enable: true
  traefik.http.services.APPNAME.loadbalancer.server.port: PORT
  # HTTP → HTTPS redirect
  traefik.http.middlewares.APPNAME-web-redirect.redirectscheme.scheme: https
  traefik.http.routers.APPNAME-insecure.rule: Host(`${APP_DOMAIN}`)
  traefik.http.routers.APPNAME-insecure.entrypoints: web
  traefik.http.routers.APPNAME-insecure.middlewares: APPNAME-web-redirect
  # HTTPS with cert
  traefik.http.routers.APPNAME.rule: Host(`${APP_DOMAIN}`)
  traefik.http.routers.APPNAME.entrypoints: websecure
  traefik.http.routers.APPNAME.tls.certresolver: myresolver
  # Local domain (no public cert)
  traefik.http.routers.APPNAME-local.rule: Host(`app.${LOCAL_DOMAIN}`)
  traefik.http.routers.APPNAME-local.tls: true
```

**Network pattern:**
```yaml
networks:
  komodo-stacks_default:
    external: true
    name: komodo-stacks_default
```

## Future Tasks

- [ ] **Investigate: Dockhand ignore labels**
  - Stacks with `dockhand.ignore=true` label (traefik, dockhand, vaultwarden, networks) still visible in Dockhand UI
  - Check if Dockhand supports this label or if a different mechanism is needed

- [ ] **Find: Backup solution for Dockhand**
  - Backup Dockhand stack configs, data, and settings
  - Evaluate Synology Hyper Backup coverage vs dedicated Docker backup tools
