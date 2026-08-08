# Justfile for Synology ContainerManager Repository
# https://github.com/casey/just

set dotenv-load := true
set shell := ["bash", "-cu"]

# Modules
mod dockhand   "dockhand/dockhand.just"
mod forgejo    "forgejo/forgejo.just"
mod synology   "synology/synology.just"
mod? docusaurus "_stacks/docusaurus/docusaurus.just"

# Default: show all commands
default:
    @just --list --unsorted

# Short module aliases
[no-cd]
d +args:
    just dockhand::{{args}}
[no-cd]
s +args:
    just synology::{{args}}

# =============================================================================
# Local Dev
# =============================================================================

# Start local dev stack (traefik + dockhand) for testing
dev-up:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Starting local dev stack (traefik + dockhand)..."
    docker network create traefik_proxy 2>/dev/null || true
    docker compose -f traefik/docker-compose.yml up -d
    docker compose -f dockhand/docker-compose.yml up -d
    echo ""
    echo "Traefik:  http://localhost:9980/dashboard/"
    echo "Dockhand: http://localhost:3080"

# Stop local dev stack
dev-down:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Stopping local dev stack..."
    docker compose -f dockhand/docker-compose.yml down
    docker compose -f traefik/docker-compose.yml down

# Restart local dev stack
dev-restart: dev-down dev-up

# Show local dev stack logs
dev-logs *args:
    docker compose -f traefik/docker-compose.yml -f dockhand/docker-compose.yml logs -f {{args}}

# =============================================================================
# Core
# =============================================================================

# Validate all compose files
validate:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "🔍 Validating compose files..."
    errors=0
    for dir in */ _stacks/*/; do
        f=$(ls "${dir}"compose.yaml "${dir}"docker-compose.yml 2>/dev/null | head -1 || true)
        [[ -z "$f" ]] && continue
        echo -n "  $f ... "
        env_opt=""; [[ -f "${dir}.env" ]] && env_opt="--env-file ${dir}.env"
        if docker compose -f "$f" $env_opt config --quiet 2>/dev/null; then
            echo "✅"
        else
            echo "❌"; docker compose -f "$f" $env_opt config 2>&1 | head -5
            ((errors++)) || true
        fi
    done
    [[ $errors -gt 0 ]] && { echo "❌ $errors error(s)"; exit 1; }
    echo "✅ All compose files valid"

# Validate a specific stack
validate-stack name:
    #!/usr/bin/env bash
    set -euo pipefail
    f=$(ls "{{name}}"/compose.yaml "{{name}}"/docker-compose.yml 2>/dev/null | head -1 || true)
    [[ -z "$f" ]] && { echo "❌ Stack '{{name}}' not found"; exit 1; }
    docker compose -f "$f" config

# Validate .env files have required vars
validate-env:
    #!/usr/bin/env bash
    set -euo pipefail
    [[ ! -f "config.env" ]] && { echo "❌ config.env missing"; exit 1; }
    errors=0
    for var in LOCAL_DOMAIN TZ; do
        grep -q "^${var}=" config.env || { echo "❌ config.env: missing $var"; ((errors++)) || true; }
    done
    for f in */.env _stacks/*/.env; do
        [[ -f "$f" ]] || continue
        grep -q "^LOCAL_DOMAIN=" "$f" || echo "⚠️  $f: missing LOCAL_DOMAIN"
    done
    [[ $errors -gt 0 ]] && exit 1
    echo "✅ Environment files OK"

# Bootstrap networks (run ONCE before deploying)
bootstrap-networks:
    docker compose -f networking.yml up -d
    @echo "✅ Networks created. Verify: docker network ls"

# =============================================================================
# Environment Sync
# =============================================================================

# Sync config.env shared vars into all stack .env files
sync-env:
    #!/usr/bin/env bash
    set -euo pipefail
    [[ ! -f "config.env" ]] && { echo "❌ config.env not found"; exit 1; }
    echo "🔄 Syncing config.env → .env files..."
    declare -A shared
    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" =~ ^# ]] && continue
        shared["$key"]="$value"
    done < config.env
    # Find all directories in root and _stacks containing .env or .env.example
    dirs=()
    for d in */; do
        [[ -d "$d" ]] || continue
        [[ "$d" == "synology/" || "$d" == "_stacks/" || "$d" == "node_modules/" || "$d" == "bin/" || "$d" == "_export/" ]] && continue
        if [[ -f "${d}.env" || -f "${d}.env.example" ]]; then
            dirs+=("$d")
        fi
    done

    if [[ -d "_stacks" ]]; then
        while IFS= read -r f; do
            d=$(dirname "$f")"/"
            # Avoid duplicates
            if [[ ! " ${dirs[*]} " =~ " ${d} " ]]; then
                dirs+=("$d")
            fi
        done < <(find _stacks -name ".env" -o -name ".env.example" 2>/dev/null)
    fi

    for dir in "${dirs[@]}"; do
        [[ -d "$dir" ]] || continue
        
        env_file="${dir}.env"
        example_file="${dir}.env.example"
        
        # If .env doesn't exist but .env.example does, initialize it
        if [[ ! -f "$env_file" && -f "$example_file" ]]; then
            echo "  🆕 Initializing $env_file from .env.example..."
            cp "$example_file" "$env_file"
        fi
        
        if [[ -f "$env_file" ]]; then
            changed=0
            for key in "${!shared[@]}"; do
                value="${shared[$key]}"
                if grep -q "^${key}=" "$env_file" 2>/dev/null; then
                    old=$(grep "^${key}=" "$env_file" | head -1 | cut -d'=' -f2-)
                    if [[ "$old" != "$value" ]]; then
                        sed -i "s|^${key}=.*|${key}=${value}|" "$env_file"
                        ((changed++)) || true
                    fi
                else
                    echo "${key}=${value}" >> "$env_file"
                    ((changed++)) || true
                fi
            done
            if [[ $changed -gt 0 ]]; then echo "  ✏️  $env_file ($changed updated)"
            else echo "  ✅ $env_file"; fi
        fi
    done

# =============================================================================
# Secrets (SOPS + AGE)
#
#   .env              — committed, functional defaults
#   .env.secrets      — decrypted from .env.secrets.enc, gitignored
#   .env.secrets.enc  — encrypted, committed
# =============================================================================

# Encrypt .env.secrets → .secrets.env [file-or-dir]
secrets-encrypt path="":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{path}}"
    enc() {
        local file="$1"
        local out
        out="$(dirname "$file")/.secrets.env"
        echo -n "  $file → $out ... "
        sops -e --input-type dotenv --output-type dotenv "$file" > "$out" 2>/dev/null \
            && echo "✅" || echo "❌"
    }
    echo "🔐 Encrypting..."
    if [[ -n "$target" ]]; then
        if [[ -f "$target" ]]; then enc "$target"
        elif [[ -d "$target" ]]; then
            for f in "$target"/.env.secrets; do
                if [[ -f "$f" ]]; then enc "$f"; fi
            done
        else echo "❌ Not found: $target"; exit 1; fi
    else
        for f in */.env.secrets _stacks/*/.env.secrets; do
            if [[ -f "$f" ]]; then enc "$f"; fi
        done
    fi

# Decrypt .secrets.env → .env.secrets [file-or-dir]
secrets-decrypt path="":
    #!/usr/bin/env bash
    set -euo pipefail
    target="{{path}}"
    dec() {
        local file="$1"
        local out
        out="$(dirname "$file")/.env.secrets"
        echo -n "  $file → $out ... "
        sops -d --input-type dotenv --output-type dotenv "$file" > "$out" 2>/dev/null \
            && echo "✅" || echo "❌"
    }
    echo "🔓 Decrypting..."
    if [[ -n "$target" ]]; then
        if [[ -f "$target" ]]; then dec "$target"
        elif [[ -d "$target" ]]; then
            for f in "$target"/.secrets.env; do
                if [[ -f "$f" ]]; then dec "$f"; fi
            done
        else echo "❌ Not found: $target"; exit 1; fi
    else
        for f in */.secrets.env _stacks/*/.secrets.env; do
            if [[ -f "$f" ]]; then dec "$f"; fi
        done
    fi

# Edit encrypted secrets in place
secrets-edit file:
    @sops --input-type dotenv --output-type dotenv "{{file}}"

# =============================================================================
# Docker Build (multi-platform, push to Forgejo registry)
# =============================================================================

# Registry base URL
LOCAL_DOMAIN := env("LOCAL_DOMAIN", "example.familyds.net")
REGISTRY := env("DOCKER_REGISTRY", "forgejo." + LOCAL_DOMAIN + "/example")


# Build, push, and deploy a stack image (full workflow)
#   just deploy-image _stacks/docusaurus
#   just deploy-image _stacks/docusaurus v1.0.0
deploy-image path tag="latest" platform="linux/amd64":
    #!/usr/bin/env bash
    set -euo pipefail
    name=$(basename "{{path}}")
    just build-image "{{path}}" "{{tag}}" "{{platform}}"
    echo "🚀 Deploying ${name} via Dockhand (force recreate + repull)..."
    just dockhand sync "${name}" true

# Build and push a stack image to the Forgejo registry
#   just build-image _stacks/docusaurus
#   just build-image _stacks/docusaurus v1.2.0
# Multi-platform (ARM + Intel):
#   just build-image _stacks/docusaurus latest "linux/amd64,linux/arm64"
build-image path tag="latest" platform="linux/amd64":
    #!/usr/bin/env bash
    set -euo pipefail
    [[ ! -f "{{path}}/Dockerfile" ]] && { echo "❌ No Dockerfile in {{path}}"; exit 1; }
    name=$(basename "{{path}}")
    
    # Ensure Docusaurus pre-requisite files exist to prevent build failures
    if [[ "${name}" == "docusaurus" ]]; then
        if [[ ! -f "{{path}}/repos.json" ]]; then
            echo "  🆕 Initializing empty {{path}}/repos.json..."
            echo "[]" > "{{path}}/repos.json"
        fi
        if [[ ! -f "{{path}}/exclude.txt" ]]; then
            echo "  🆕 Initializing empty {{path}}/exclude.txt..."
            touch "{{path}}/exclude.txt"
        fi
    fi

    image="{{REGISTRY}}/${name}:{{tag}}"
    echo "🔨 Building ${image} ({{platform}})..."
    docker buildx build \
        --platform "{{platform}}" \
        -t "${image}" \
        --push \
        "{{path}}"
    echo "✅ Pushed ${image}"

# =============================================================================
# Generate
# =============================================================================

# Generate SERVICES.md with service URLs and reverse proxy guide
gen-services:
    #!/usr/bin/env bash
    set -euo pipefail
    source config.env
    out="SERVICES.md"
    table_header="| Service | URL | Port | Image |\n|---------|-----|------|-------|"
    scan() {
        local dir="$1"
        local f name host port image url
        f=$(ls "${dir}"compose.yaml "${dir}"docker-compose.yml 2>/dev/null | head -1 || true)
        [[ -z "$f" ]] && return
        name=$(basename "$dir")
        [[ "$name" == "minio" ]] && return
        host=$(grep -oP "Host\(\x60\K[^\x60]+" "$f" 2>/dev/null | head -1 || true)
        [[ -z "$host" ]] && return
        host=$(echo "$host" | sed "s/\${LOCAL_DOMAIN:-[^}]*}/${LOCAL_DOMAIN}/g;s/\${LOCAL_DOMAIN}/${LOCAL_DOMAIN}/g")
        port=$(grep -oP 'loadbalancer\.server\.port=\K[0-9]+' "$f" 2>/dev/null | head -1 || echo "-")
        image=$(grep -oP 'image:\s*\K\S+' "$f" 2>/dev/null | head -1 || echo "-")
        url="https://${host}"
        [[ "$name" == "traefik" ]] && url="https://traefik.${LOCAL_DOMAIN}/dashboard/"
        echo "| ${name} | ${url} | ${port} | \`${image}\` |"
    }
    {
        echo "# Services — ${LOCAL_DOMAIN}"
        echo ""
        echo "> Auto-generated by \`just gen-services\`"
        echo ""
        echo "## Synology ContainerManager (Infrastructure)"
        echo ""
        echo -e "$table_header"
    } > "$out"
    for d in */; do scan "$d"; done >> "$out"
    {
        echo ""
        echo "## Dockhand / Komodo Stacks"
        echo ""
        echo -e "$table_header"
    } >> "$out"
    for d in _stacks/*/; do scan "$d"; done >> "$out"
    {
        echo ""
        echo "## Reverse Proxy Setup"
        echo ""
        echo "### Traffic Flow"
        echo ""
        echo '```'
        echo "Browser :443 → Synology Reverse Proxy → Traefik :${TRAEFIK_HTTP_PORT:-9980} → Container"
        echo '```'
        echo ""
        echo "### New Entry (DSM → Control Panel → Login Portal → Advanced → Reverse Proxy)"
        echo ""
        echo "| Field | Value |"
        echo "|-------|-------|"
        echo "| Source | HTTPS / \`<svc>.${LOCAL_DOMAIN}\` / 443 |"
        echo "| Destination | HTTP / \`localhost\` / ${TRAEFIK_HTTP_PORT:-9980} |"
        echo ""
        echo "### DNS"
        echo ""
        echo '```bash'
        echo "# MikroTik wildcard"
        echo "/ip dns static add name=.${LOCAL_DOMAIN} address=${NAS_IP} regexp=\".*\\\\.$(echo ${LOCAL_DOMAIN} | sed 's/\./\\\\./g')\""
        echo "# Pi-hole / dnsmasq"
        echo "address=/${LOCAL_DOMAIN}/${NAS_IP}"
        echo '```'
        echo ""
        echo "### Checklist"
        echo ""
        echo "- [ ] Traefik labels in compose (\`Host()\`, \`entrypoints=web\`, \`loadbalancer.server.port\`)"
        echo "- [ ] Synology reverse proxy entry (HTTPS :443 → HTTP localhost:${TRAEFIK_HTTP_PORT:-9980})"
        echo "- [ ] DNS record (\`<svc>.${LOCAL_DOMAIN}\` → \`${NAS_IP}\`)"
        echo "- [ ] Certificate assigned in DSM → Security → Certificate → Settings"
    } >> "$out"
    echo "✅ Generated $out"
