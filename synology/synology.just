# Synology DSM management recipes
# Requires: admin/root access on the NAS, jq, curl
#
# Usage:
#   just synology reverse-proxy-add calibre.example.familyds.net
#   just synology reverse-proxy-add calibre-fiction.example.familyds.net
#   just synology reverse-proxy-list
#   just synology reverse-proxy-scan

set shell := ["fish", "-c"]

# Status prefixes (colored)
OK   := `printf '\033[32m✓\033[0m'`
FAIL := `printf '\033[31m✗\033[0m'`
WARN := `printf '\033[33m⚠\033[0m'`
SKIP := `printf '\033[36m⏭\033[0m'`

# DSM API base URL (local access)
DSM_URL := env("DSM_URL", "https://localhost:5001")
DSM_USER := env("DSM_USER", "admin")
# Traefik internal port (destination for all reverse proxy entries)
TRAEFIK_PORT := env("TRAEFIK_HTTP_PORT", "9980")

# [private] Login to DSM API and return session token
_dsm-login:
    #!/usr/bin/env fish
    if not set -q DSM_PASS
        read -s -P "DSM password for {{DSM_USER}}: " DSM_PASS; echo ""
    end
    set -l resp (curl -sk -X POST "{{DSM_URL}}/webapi/auth.cgi" \
        -d "api=SYNO.API.Auth&version=6&method=login&account={{DSM_USER}}&passwd=$DSM_PASS&format=sid" 2>/dev/null)
    set -l sid (echo $resp | jq -r '.data.sid // empty')
    test -z "$sid"; and begin; echo "{{FAIL}} DSM login failed: "(echo $resp | jq -r '.error // .' 2>/dev/null); exit 1; end
    echo $sid

# Add a reverse proxy entry (HTTPS subdomain -> Traefik)
reverse-proxy-add hostname:
    #!/usr/bin/env fish
    set -l sid (just synology _dsm-login)
    # Check if entry already exists
    set -l existing (curl -sk "{{DSM_URL}}/webapi/entry.cgi?api=SYNO.Core.ReverseProxy&version=1&method=get&_sid=$sid" 2>/dev/null)
    set -l found (echo $existing | jq -r --arg h "{{hostname}}" '.data[]? | select(.origin.fqdn == $h) | .id // empty' 2>/dev/null)
    if test -n "$found"
        echo "{{SKIP}} {{hostname}} already exists (id: $found)"
        # Logout
        curl -sk "{{DSM_URL}}/webapi/auth.cgi?api=SYNO.API.Auth&version=6&method=logout&_sid=$sid" >/dev/null 2>&1
        exit 0
    end
    # Create entry: HTTPS hostname:443 -> HTTP localhost:TRAEFIK_PORT
    set -l payload (jq -n \
        --arg fqdn "{{hostname}}" \
        --argjson dport {{TRAEFIK_PORT}} \
        '{
            name: $fqdn,
            origin: {
                protocol: "https",
                fqdn: $fqdn,
                port: 443
            },
            destination: {
                protocol: "http",
                hostname: "localhost",
                port: $dport
            },
            customHeaders: [
                {key: "X-Real-IP", value: "$remote_addr"},
                {key: "X-Forwarded-For", value: "$proxy_add_x_forwarded_for"},
                {key: "X-Forwarded-Proto", value: "$scheme"}
            ]
        }')
    set -l resp (curl -sk -X POST "{{DSM_URL}}/webapi/entry.cgi" \
        -d "api=SYNO.Core.ReverseProxy&version=1&method=create&_sid=$sid" \
        --data-urlencode "rule=$payload" 2>/dev/null)
    set -l success (echo $resp | jq -r '.success // false')
    if test "$success" = "true"
        echo "{{OK}} {{hostname}}:443 -> localhost:{{TRAEFIK_PORT}}"
    else
        echo "{{FAIL}} Failed to add {{hostname}}: "(echo $resp | jq -r '.error // .' 2>/dev/null)
    end
    # Logout
    curl -sk "{{DSM_URL}}/webapi/auth.cgi?api=SYNO.API.Auth&version=6&method=logout&_sid=$sid" >/dev/null 2>&1

# List all reverse proxy entries
reverse-proxy-list:
    #!/usr/bin/env fish
    set -l sid (just synology _dsm-login)
    echo "DSM Reverse Proxy Entries:"
    echo ""
    curl -sk "{{DSM_URL}}/webapi/entry.cgi?api=SYNO.Core.ReverseProxy&version=1&method=get&_sid=$sid" 2>/dev/null \
        | jq -r '.data[]? | "  \(.origin.protocol)://\(.origin.fqdn):\(.origin.port) -> \(.destination.protocol)://\(.destination.hostname):\(.destination.port)"' 2>/dev/null \
        ; or echo "  (none or API not available)"
    # Logout
    curl -sk "{{DSM_URL}}/webapi/auth.cgi?api=SYNO.API.Auth&version=6&method=logout&_sid=$sid" >/dev/null 2>&1

# Delete a reverse proxy entry by hostname
reverse-proxy-rm hostname:
    #!/usr/bin/env fish
    set -l sid (just synology _dsm-login)
    set -l existing (curl -sk "{{DSM_URL}}/webapi/entry.cgi?api=SYNO.Core.ReverseProxy&version=1&method=get&_sid=$sid" 2>/dev/null)
    set -l id (echo $existing | jq -r --arg h "{{hostname}}" '.data[]? | select(.origin.fqdn == $h) | .id // empty' 2>/dev/null)
    if test -z "$id"
        echo "{{WARN}} {{hostname}} not found"
        curl -sk "{{DSM_URL}}/webapi/auth.cgi?api=SYNO.API.Auth&version=6&method=logout&_sid=$sid" >/dev/null 2>&1
        exit 1
    end
    set -l resp (curl -sk -X POST "{{DSM_URL}}/webapi/entry.cgi" \
        -d "api=SYNO.Core.ReverseProxy&version=1&method=delete&id=$id&_sid=$sid" 2>/dev/null)
    set -l success (echo $resp | jq -r '.success // false')
    if test "$success" = "true"
        echo "{{OK}} Removed {{hostname}} (id: $id)"
    else
        echo "{{FAIL}} Failed to remove {{hostname}}: "(echo $resp | jq -r '.error // .' 2>/dev/null)
    end
    curl -sk "{{DSM_URL}}/webapi/auth.cgi?api=SYNO.API.Auth&version=6&method=logout&_sid=$sid" >/dev/null 2>&1

# Scan all compose files and add missing reverse proxy entries
reverse-proxy-scan:
    #!/usr/bin/env fish
    echo "Scanning compose files for Traefik Host rules..."
    set -l sid (just synology _dsm-login)
    # Get existing entries
    set -l existing (curl -sk "{{DSM_URL}}/webapi/entry.cgi?api=SYNO.Core.ReverseProxy&version=1&method=get&_sid=$sid" 2>/dev/null)
    set -l added 0; set -l skipped 0
    # Find all Host() rules in compose files
    for f in */docker-compose.yml */compose.yaml _stacks/*/compose.yaml _stacks/*/docker-compose.yml
        test -f "$f"; or continue
        for host in (grep -oP "Host\(\x60\K[^\x60]+" "$f" 2>/dev/null)
            # Resolve variables
            set -l resolved (echo $host | sed "s/\\\${LOCAL_DOMAIN[^}]*}/$LOCAL_DOMAIN/g")
            # Check if exists
            set -l found (echo $existing | jq -r --arg h "$resolved" '.data[]? | select(.origin.fqdn == $h) | .id // empty' 2>/dev/null)
            if test -n "$found"
                echo "  {{SKIP}} $resolved (exists)"
                set skipped (math $skipped + 1)
            else
                echo -n "  $resolved ... "
                set -l payload (jq -n --arg fqdn "$resolved" --argjson dport {{TRAEFIK_PORT}} '{name:$fqdn, origin:{protocol:"https",fqdn:$fqdn,port:443}, destination:{protocol:"http",hostname:"localhost",port:$dport}, customHeaders:[{key:"X-Real-IP",value:"$remote_addr"},{key:"X-Forwarded-For",value:"$proxy_add_x_forwarded_for"},{key:"X-Forwarded-Proto",value:"$scheme"}]}')
                set -l resp (curl -sk -X POST "{{DSM_URL}}/webapi/entry.cgi" \
                    -d "api=SYNO.Core.ReverseProxy&version=1&method=create&_sid=$sid" \
                    --data-urlencode "rule=$payload" 2>/dev/null)
                set -l success (echo $resp | jq -r '.success // false')
                test "$success" = "true"; and begin; echo "{{OK}}"; set added (math $added + 1); end; or echo "{{FAIL}}"
            end
        end
    end
    echo ""
    echo "Done: $added added, $skipped skipped"
    curl -sk "{{DSM_URL}}/webapi/auth.cgi?api=SYNO.API.Auth&version=6&method=logout&_sid=$sid" >/dev/null 2>&1
