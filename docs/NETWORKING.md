# Networking Architecture

## Network Isolation Modes

Stacks can operate in different network isolation modes based on security requirements:

| Mode | Internet | LAN Access | User Access | Use Case |
|------|----------|------------|-------------|----------|
| `isolated` | ✗ | ✗ | Traefik only | Secure apps (vaultwarden, passwords) |
| `internet` | ✓ | ✗ | Traefik only | Apps needing external APIs |
| `lan` | ✗* | ✓ | Traefik | NAS integration (beets, minio) |

*LAN mode: internet access configurable but disabled by default

## Network Topology

```
                        Internet
                            │
                            ▼
┌───────────────────────────────────────────────────────────────┐
│                     Synology NAS                               │
│                   192.168.88.200                               │
│                                                                │
│  ┌──────────────────────────────────────────────────────────┐ │
│  │                      Traefik                              │ │
│  │                    :80 / :443                             │ │
│  │                   *.acme.lan                              │ │
│  └─────────┬─────────────┬─────────────┬────────────────────┘ │
│            │             │             │                       │
│  ┌─────────▼───────┐ ┌───▼───────┐ ┌───▼───────┐             │
│  │  net_isolated   │ │net_internet│ │  net_lan  │             │
│  │                 │ │           │ │           │             │
│  │ No Internet     │ │ Internet  │ │ LAN access│             │
│  │ No LAN          │ │ No LAN    │ │ No Internet│            │
│  │                 │ │           │ │ (default) │             │
│  │ ┌─────────────┐ │ │┌─────────┐│ │┌─────────┐│             │
│  │ │ vaultwarden │ │ ││ app-x  ││ ││  minio  ││             │
│  │ └─────────────┘ │ │└─────────┘│ │└─────────┘│             │
│  └─────────────────┘ └───────────┘ └───────────┘             │
│                                                                │
│  ┌──────────────────────────────────────────────────────────┐ │
│  │                    traefik_proxy                          │ │
│  │           (all services connect for routing)              │ │
│  └──────────────────────────────────────────────────────────┘ │
└───────────────────────────────────────────────────────────────┘
```

## Docker Networks

### traefik_proxy (required for all exposed services)
- Purpose: Service discovery and routing
- All services that need Traefik exposure must join this network
- Traefik communicates with containers over this network

### net_isolated
- No internet access
- No LAN access  
- Only reachable via Traefik
- For: security-sensitive applications

### net_internet
- Internet access allowed
- No LAN/Synology access
- Only reachable via Traefik
- For: apps that need external APIs but shouldn't access local resources

### net_lan
- LAN access (192.168.88.0/24)
- No internet by default (configurable)
- For: apps that need Synology shared folders or local services

## Implementation

Networks are created by the Traefik infrastructure stack and referenced as external by application stacks.

### Stack Configuration Example

```yaml
services:
  myapp:
    networks:
      - traefik_proxy  # Required for Traefik routing
      - net_isolated   # Choose isolation mode
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.myapp.rule=Host(`myapp.${LOCAL_DOMAIN}`)"

networks:
  traefik_proxy:
    external: true
  net_isolated:
    external: true
```

## DNS Requirements

Point `*.${LOCAL_DOMAIN}` to the Synology NAS IP:

**Option A: Router DNS (MikroTik, Pi-hole, etc.)**
```
*.nas.home.acme.com  →  192.168.88.200  (acme)
*.justworks.familyds.net       →  10.10.2.12     (home)
```

**Option B: /etc/hosts (per client)**
```
192.168.88.200  minio.nas.home.acme.com traefik.nas.home.acme.com
```

**Domain recommendations:**
- `.<owned-domain>` - Best practice, e.g., `justworks.familyds.net` (split-horizon DNS)
- `.home.arpa` - RFC 8375 standard for home networks
- `.lan` - Common convention, no conflicts
- `.local` - Avoid (reserved for mDNS/Bonjour)

## Synology ContainerManager Notes

ContainerManager supports:
- Bridge networks (default)
- Host network (use sparingly)
- Custom bridge networks with `docker network create`

Network creation must be done via SSH or Dockhand, not ContainerManager UI.
