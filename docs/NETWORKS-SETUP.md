# Synology ContainerManager Network Setup

Step-by-step guide to configure Docker networks for this repository.

## Overview

This repository uses four Docker networks for traffic isolation:

| Network | Purpose | Internet | LAN | Internal |
|---------|---------|----------|-----|----------|
| `traefik_proxy` | Traefik ↔ container routing | - | - | No |
| `net_isolated` | Maximum security apps | ✗ | ✗ | Yes |
| `net_internet` | Apps needing external APIs | ✓ | ✗ | No |
| `net_lan` | Apps needing NAS/LAN access | ✗ | ✓ | No |

**Key point**: Networks are created automatically when you deploy the Traefik stack. Manual creation is only needed for troubleshooting.

---

## Method 1: Bootstrap Script (Recommended)

Networks are defined in `_infra/networks/docker-compose.yml`. Run once via SSH before deploying any stacks.

### Steps

1. **SSH into Synology**
   ```bash
   ssh admin@<NAS_IP>
   cd /volume1/docker
   ```

2. **Bootstrap networks**
   ```bash
   just bootstrap-networks
   ```
   
   Or manually:
   ```bash
   cd _infra/networks && docker compose up -d
   ```

3. **Verify in ContainerManager**
   - Open DSM → ContainerManager → **Network**
   - You should see: `traefik_proxy`, `net_isolated`, `net_internet`, `net_lan`

4. **Deploy Traefik** (now uses existing networks)
   - ContainerManager → Project → Create
   - Path: `/docker/_infra/traefik`

5. **Deploy application stacks**
   - ContainerManager → Project → Create
   - Select any stack from `_stack/`

### Why This Approach?

- **Networks exist before any stack** - no dependency on Traefik being first
- **ContainerManager shows networks** - visible in UI immediately
- **Idempotent** - safe to run multiple times
- **Easy cleanup** - `just remove-networks` when needed

---

## Method 2: ContainerManager UI (Manual)

Use this if you need to create networks before Traefik, or for troubleshooting.

### Create traefik_proxy Network

1. Open **ContainerManager → Network**
2. Click **Create**
3. Configure:
   - **Network name**: `traefik_proxy`
   - **Enable IPv4**: ✓
   - **Subnet**: Leave as auto (or `172.20.0.0/16`)
   - **Gateway**: Leave as auto
   - **Enable IPv6**: ✗ (optional)
4. Click **Apply**

### Create net_isolated Network (Internal)

1. Click **Create**
2. Configure:
   - **Network name**: `net_isolated`
   - **Enable IPv4**: ✓
   - **Subnet**: `172.21.0.0/16` (or auto)
   - **Internal network**: ✓ ← **CRITICAL** (blocks all external access)
3. Click **Apply**

### Create net_internet Network

1. Click **Create**
2. Configure:
   - **Network name**: `net_internet`
   - **Enable IPv4**: ✓
   - **Subnet**: `172.22.0.0/16` (or auto)
   - **Internal network**: ✗
3. Click **Apply**

### Create net_lan Network

1. Click **Create**
2. Configure:
   - **Network name**: `net_lan`
   - **Enable IPv4**: ✓
   - **Subnet**: `172.23.0.0/16` (or auto)
   - **Internal network**: ✗
3. Click **Apply**

> **Note**: The `net_lan` network requires additional iptables rules to restrict internet access while allowing LAN. See [Advanced Configuration](#advanced-net_lan-configuration) below.

---

## Method 3: SSH Command Line

For automation or when UI is unavailable.

```bash
# SSH into Synology
ssh admin@<NAS_IP>

# Create networks
docker network create --driver bridge traefik_proxy

docker network create --driver bridge --internal net_isolated

docker network create --driver bridge net_internet

docker network create --driver bridge \
  --opt com.docker.network.bridge.enable_ip_masquerade=false \
  net_lan

# Verify
docker network ls
docker network inspect traefik_proxy
```

---

## Connecting Containers to Networks

### Via docker-compose.yml (Recommended)

```yaml
services:
  myapp:
    image: myapp:latest
    networks:
      - traefik_proxy    # Required for Traefik routing
      - net_isolated     # Choose ONE isolation network
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.myapp.rule=Host(`myapp.${LOCAL_DOMAIN}`)"

networks:
  traefik_proxy:
    external: true
  net_isolated:
    external: true
```

### Via ContainerManager UI

1. **ContainerManager → Container → Select container → Settings**
2. Click **Network** tab
3. Click **Add**
4. Select network from dropdown
5. Click **Apply**

### Via SSH

```bash
# Connect running container to network
docker network connect traefik_proxy myapp

# Disconnect from network
docker network disconnect bridge myapp
```

---

## Verification

### Check Container Networks

```bash
# List networks a container is connected to
docker inspect myapp --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}'

# Expected for isolated app: traefik_proxy net_isolated
```

### Test Network Isolation

```bash
# Enter container shell
docker exec -it myapp sh

# Test internet access (should fail for net_isolated)
wget -q --spider http://google.com && echo "Internet: OK" || echo "Internet: BLOCKED"

# Test LAN access (should fail for net_isolated and net_internet)
ping -c 1 192.168.88.1 && echo "LAN: OK" || echo "LAN: BLOCKED"
```

### Expected Results by Network

| Network | Internet Test | LAN Test |
|---------|---------------|----------|
| `net_isolated` | BLOCKED | BLOCKED |
| `net_internet` | OK | BLOCKED |
| `net_lan` | BLOCKED* | OK |

*With proper iptables rules configured.

---

## Advanced: net_lan Configuration

The `net_lan` network needs iptables rules to allow LAN access while blocking internet.

### Option A: Synology Firewall (DSM UI)

1. **Control Panel → Security → Firewall**
2. Create rule:
   - Source: `172.23.0.0/16` (net_lan subnet)
   - Destination: `192.168.88.0/24` (your LAN)
   - Action: Allow
3. Create rule:
   - Source: `172.23.0.0/16`
   - Destination: All
   - Action: Deny

### Option B: iptables (SSH)

```bash
# Get net_lan subnet (usually 172.23.0.0/16)
NET_LAN_SUBNET=$(docker network inspect net_lan --format '{{(index .IPAM.Config 0).Subnet}}')

# Allow LAN access
sudo iptables -I DOCKER-USER -s $NET_LAN_SUBNET -d 192.168.88.0/24 -j ACCEPT

# Block internet (already handled by enable_ip_masquerade=false)
```

> **Note**: iptables rules don't persist across reboots on Synology. Use Task Scheduler to reapply on boot.

---

## Troubleshooting

### "Network not found" Error

```
ERROR: Network traefik_proxy declared as external, but could not be found
```

**Solution**: Deploy Traefik stack first, or create networks manually.

### Container Can't Reach Another Container

1. Verify both containers are on `traefik_proxy`:
   ```bash
   docker network inspect traefik_proxy --format '{{range .Containers}}{{.Name}} {{end}}'
   ```

2. Check container DNS resolution:
   ```bash
   docker exec myapp ping otherapp
   ```

### Traefik Can't Route to Container

1. Verify container has `traefik.enable=true` label
2. Verify container is on `traefik_proxy` network
3. Check Traefik dashboard: `http://traefik.<LOCAL_DOMAIN>:8080`

### Network Subnet Conflicts

If auto-assigned subnets conflict with your LAN:

```bash
# Remove and recreate with specific subnet
docker network rm net_lan
docker network create --driver bridge --subnet 172.30.0.0/16 net_lan
```

---

## Network Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────┐
│                        Synology NAS                              │
│                                                                  │
│  ┌────────────────────────────────────────────────────────────┐ │
│  │                     traefik_proxy                           │ │
│  │              (all routed services connect)                  │ │
│  │                                                             │ │
│  │   ┌─────────┐  ┌─────────┐  ┌─────────┐  ┌─────────┐      │ │
│  │   │ Traefik │  │ Homarr  │  │Vaultwrdn│  │ Wiki.js │      │ │
│  │   └────┬────┘  └────┬────┘  └────┬────┘  └────┬────┘      │ │
│  └────────┼────────────┼────────────┼────────────┼───────────┘ │
│           │            │            │            │              │
│  ┌────────┼────────────┼────────────┼────────────┼───────────┐ │
│  │        │            │            │            │            │ │
│  │  ┌─────▼─────┐ ┌────▼────┐ ┌─────▼─────┐ ┌────▼────┐      │ │
│  │  │net_internet│ │ net_lan │ │net_isolated│ │ net_lan │      │ │
│  │  │ (homarr)  │ │(wiki-db)│ │(vaultwrdn)│ │(wiki.js)│      │ │
│  │  └───────────┘ └─────────┘ └───────────┘ └─────────┘      │ │
│  │      ↓              ↓            ✗             ↓           │ │
│  │   Internet        LAN         Blocked         LAN          │ │
│  └────────────────────────────────────────────────────────────┘ │
│                                                                  │
│  Port 80/443 ←── External Traffic                               │
└─────────────────────────────────────────────────────────────────┘
```

---

## Quick Reference

| Task | Command/Action |
|------|----------------|
| List networks | `docker network ls` |
| Inspect network | `docker network inspect <name>` |
| Create network | `docker network create --driver bridge <name>` |
| Create internal network | `docker network create --driver bridge --internal <name>` |
| Connect container | `docker network connect <network> <container>` |
| Disconnect container | `docker network disconnect <network> <container>` |
| Remove network | `docker network rm <name>` |
| Prune unused | `docker network prune` |

---

## See Also

- [NETWORKING.md](NETWORKING.md) - Network architecture overview
- [DEPLOYMENT.md](DEPLOYMENT.md) - Full deployment guide
- [Traefik docker-compose.yml](../_infra/traefik/docker-compose.yml) - Network definitions
