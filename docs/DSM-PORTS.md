# DSM Port Configuration for Traefik

Synology's system nginx uses ports 80/443 for QuickConnect, local hostname access, and HTTPS redirects. These cannot be easily freed without disabling Synology features.

## Default Setup (Recommended)

Traefik runs on alternate ports to avoid conflicts with Synology's nginx.

| Service | Port | Purpose |
|---------|------|---------|
| Synology nginx | 80 | QuickConnect, local redirects |
| Synology nginx | 443 | HTTPS, QuickConnect |
| Synology nginx | 8880 | Reserved by DSM |
| DSM | 5000 | HTTP web interface |
| DSM | 5001 | HTTPS web interface |
| Traefik | 9980 | HTTP entrypoint |
| Traefik | 9943 | HTTPS entrypoint (disabled) |

### Traefik Config

`_infra/traefik/.env`:

```bash
TRAEFIK_HTTP_PORT=9980
TRAEFIK_HTTPS_PORT=9943
TRAEFIK_DASHBOARD_PORT=9980
```

### Access URLs

| Service | URL |
|---------|-----|
| Traefik Dashboard | `http://traefik.justworks.familyds.net:9980` |
| Apps (HTTP) | `http://<app>.justworks.familyds.net:9980` |
| Apps (HTTPS) | `https://<app>.justworks.familyds.net:9943` (disabled) |
| DSM | `https://10.10.2.12:5001` |

## Why Not Port 80?

Synology's nginx binds to port 80 for:

1. **Local hostname** (`ds923`, `ds923.local`) - redirect to HTTPS
2. **QuickConnect** (`*.direct.quickconnect.to`) - relay service  
3. **Default server** - catch-all redirect

These are configured in `/etc/nginx/nginx.conf` which DSM regenerates automatically. Manual edits are overwritten on DSM updates.

## Alternative: Free Port 80 (Not Recommended)

If you must have Traefik on port 80:

1. **Disable QuickConnect**: Control Panel → External Access → QuickConnect → Disable
2. **Disable local hostname redirect**: Not easily possible without breaking DSM features

Even then, Synology may re-enable port 80 listeners on updates.

## HTTPS / Let's Encrypt Considerations

### Current State

- DSM has LE cert for `justworks.familyds.net` (Synology DDNS)
- Traefik serves `*.justworks.familyds.net` (different domain)
- **Cannot reuse DSM's cert** - different domain, different service

### Future Options

1. **Traefik LE integration** - Traefik can obtain its own LE certs for `*.justworks.familyds.net`
   - Requires DNS challenge (wildcard) or HTTP challenge (port 80 public)
   - Only works if domain is publicly resolvable

2. **Self-signed certs** - For internal use only
   - Generate with `openssl` or `mkcert`
   - Mount in Traefik at `${DOCKER_DATA}/traefik/certs/`

3. **HTTP only** - Acceptable for internal LAN services
   - Current approach: Traefik on port 80, no HTTPS
   - Fine for home network, not for sensitive data

### Synology Certificate Location

DSM stores LE certs at:
```
/usr/syno/etc/certificate/_archive/<cert-id>/
├── cert.pem
├── chain.pem
├── fullchain.pem
└── privkey.pem
```

**Not recommended to share** - DSM manages renewal, Traefik would need its own copy synced.

## Verification

After changing DSM port:

```bash
# DSM should respond on new port
curl -sI http://10.10.2.12:5080/

# Port 80 should be free (connection refused)
curl -sI http://10.10.2.12:80/

# Start Traefik
cd /volume1/docker/_infra/traefik
docker compose up -d

# Traefik should respond on port 80
curl -sI http://10.10.2.12:80/
```

## See Also

- [DEPLOYMENT.md](DEPLOYMENT.md) - Full deployment guide
- [NETWORKING.md](NETWORKING.md) - Network architecture
