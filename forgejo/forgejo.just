# Forgejo management recipes

set shell := ["fish", "-c"]

# Secure/Insecure Curl command
CURL := "curl -k"

# Status prefixes (colored)
OK   := `printf '\033[32m✓\033[0m'`
FAIL := `printf '\033[31m✗\033[0m'`
WARN := `printf '\033[33m⚠\033[0m'`

# Create admin user (interactive)
create-admin user="admin" email="admin@example.com":
    #!/usr/bin/env fish
    read -s -P "Password for {{user}}: " pw; echo ""
    docker exec -u git forgejo forgejo admin user create --username "{{user}}" --password "$pw" --email "{{email}}" --admin
    echo "OK Admin user '{{user}}' created"

# List users
users:
    docker exec -u git forgejo forgejo admin user list

# Show version
version:
    docker exec forgejo forgejo --version

# Backup data via Forgejo built-in dump (works with named volumes)
backup:
    #!/usr/bin/env fish
    set -l ts (date +%Y%m%d-%H%M%S)
    set -l out "forgejo-backup-$ts.zip"
    echo "Backing up Forgejo data..."
    docker exec -u git forgejo forgejo dump -c /data/gitea/conf/app.ini -f "/tmp/$out" 2>&1
    docker cp "forgejo:/tmp/$out" "./$out"
    docker exec forgejo rm -f "/tmp/$out"
    echo "{{OK}} Backup: $out ("(du -h "$out" | cut -f1)")"

# Restore from a Forgejo/Gitea dump zip (produced by `forgejo dump` or `gitea dump`)
# Note: SQLite dumps only. For PostgreSQL dumps see README migration guide.
restore file:
    #!/usr/bin/env fish
    test -f "{{file}}"; or begin; echo "{{FAIL}} File not found: {{file}}"; exit 1; end
    echo "WARNING: This will REPLACE all data in the forgejo-data volume"
    read -P "Type YES to confirm: " confirm
    test "$confirm" = "YES"; or begin; echo "Aborted"; exit 0; end

    # Stop Forgejo
    docker compose -f forgejo/docker-compose.yml down

    # Use a temporary alpine container to access the named volume
    set -l abs_file (realpath "{{file}}")
    docker run --rm \
        -v forgejo-data:/data \
        -v "$abs_file:/backup/restore.zip:ro" \
        alpine sh -c '
            apk add --no-cache unzip sqlite >/dev/null 2>&1
            cd /tmp && unzip -q /backup/restore.zip

            if [ -f gitea-repo.zip ]; then
                echo "  Restoring repositories..."
                rm -rf /data/gitea-repositories
                mkdir -p /data/gitea-repositories
                unzip -q gitea-repo.zip -d /data/gitea-repositories/
            fi

            if [ -f gitea-custom.zip ]; then
                echo "  Restoring custom files..."
                mkdir -p /data/gitea/custom
                unzip -q gitea-custom.zip -d /data/gitea/custom/
            fi

            if [ -f gitea-data.zip ]; then
                echo "  Restoring LFS/attachments..."
                unzip -q gitea-data.zip -d /data/gitea/
            fi

            if [ -f gitea-db.sql ]; then
                echo "  Restoring SQLite database..."
                rm -f /data/gitea/forgejo.db
                sqlite3 /data/gitea/forgejo.db < gitea-db.sql
            fi

            chown -R 1000:1000 /data
            echo "  Done."
        '

    docker compose -f forgejo/docker-compose.yml up -d
    echo "{{OK}} Restored. Check logs: just forgejo logs"

# Create a service account for registry access (pull/push images only)
# Requires: FORGEJO_ADMIN_TOKEN env var (admin personal access token)
#   just forgejo create-registry-user
#   just forgejo create-registry-user sa-registry-ro read:package
create-registry-user user="sa-registry" scope="read:package,write:package":
    #!/usr/bin/env fish
    set -l domain (grep '^LOCAL_DOMAIN=' .env | cut -d= -f2)
    set -l api "https://forgejo.$domain/api/v1"
    set -l pw (openssl rand -base64 24)

    # Require admin token
    if not set -q FORGEJO_ADMIN_TOKEN; or test -z "$FORGEJO_ADMIN_TOKEN"
        echo "{{FAIL}} Set FORGEJO_ADMIN_TOKEN (admin personal access token)"
        echo "  Create at: https://forgejo.$domain/-/user/settings/applications"
        exit 1
    end

    # Create user via admin API
    set -l resp ({{CURL}} -sf -X POST "$api/admin/users" \
        -H "Authorization: token $FORGEJO_ADMIN_TOKEN" \
        -H "Content-Type: application/json" \
        -d "{\"username\":\"{{user}}\",\"password\":\"$pw\",\"email\":\"{{user}}@localhost\",\"must_change_password\":false,\"visibility\":\"private\"}" 2>/dev/null)
    if test $status -ne 0
        echo "{{WARN}} User may already exist, resetting password..."
    end

    # Reset password to known value (needed for token creation via basic auth)
    {{CURL}} -sf -X PATCH "$api/admin/users/{{user}}" \
        -H "Authorization: token $FORGEJO_ADMIN_TOKEN" \
        -H "Content-Type: application/json" \
        -d "{\"password\":\"$pw\",\"must_change_password\":false,\"source_id\":0,\"login_name\":\"{{user}}\"}" >/dev/null 2>&1

    # Generate scoped token via basic auth (Forgejo requires basic auth for token creation)
    set -l scopes_json (echo "{{scope}}" | string split "," | while read s; printf '"%s",' $s; end | string trim -r -c ,)
    set -l resp ({{CURL}} -sf -X POST "$api/users/{{user}}/tokens" \
        -u "{{user}}:$pw" \
        -H "Content-Type: application/json" \
        -d "{\"name\":\"auto-"(date +%s)"\", \"scopes\": [$scopes_json]}" 2>/dev/null)
    or begin
        echo "{{FAIL}} Token creation failed"
        echo "  Manual fallback:"
        echo "    1. Login as {{user}} at https://forgejo.$domain (password: $pw)"
        echo "    2. Settings -> Applications -> Generate token (scopes: {{scope}})"
        exit 1
    end
    set -l token (echo $resp | jq -r '.sha1 // .token // empty')

    echo ""
    echo "{{OK}} Registry service account created:"
    echo "  User:     {{user}}"
    echo "  Password: $pw"
    echo "  Token:    $token"
    echo "  Scopes:   {{scope}}"
    echo ""
    echo "Login:"
    echo "  docker login forgejo.$domain -u {{user}} -p $token"

# Reset password for a user and print the new password
# Works locally via API (set FORGEJO_ADMIN_TOKEN) or on NAS via docker exec
reset-password user:
    #!/usr/bin/env fish
    set -l pw (openssl rand -base64 24)
    if set -q FORGEJO_ADMIN_TOKEN; and test -n "$FORGEJO_ADMIN_TOKEN"
        set -l domain (grep '^LOCAL_DOMAIN=' .env | cut -d= -f2)
        {{CURL}} -sf -X PATCH "https://forgejo.$domain/api/v1/admin/users/{{user}}" \
            -H "Authorization: token $FORGEJO_ADMIN_TOKEN" \
            -H "Content-Type: application/json" \
            -d "{\"password\":\"$pw\",\"must_change_password\":false}" >/dev/null
        or begin; echo "{{FAIL}} API call failed"; exit 1; end
    else
        docker exec -u git forgejo forgejo admin user change-password --username "{{user}}" --password "$pw"
    end
    echo "{{OK}} Password reset for {{user}}"
    echo "  New password: $pw"
