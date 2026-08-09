# Dockhand operational recipes
#
# Day-to-day:
#   just d sync paperless
#   just d deploy homepage
#   just d list
#   just d info joplin
#   just d env joplin
#   just d set-secret KEY val stack
#   just d set-secrets-from file stack

set shell := ["fish", "-c"]

# Optional Basic Auth credentials for Dockhand API (format: username:password)
DOCKHAND_AUTH := env("DOCKHAND_AUTH", `grep '^DOCKHAND_AUTH=' .env 2>/dev/null | cut -d'=' -f2- || echo ''`)

# Secure/Insecure Curl command (with optional basic auth support)
CURL := "curl -k" + (if DOCKHAND_AUTH != "" { " -u '" + DOCKHAND_AUTH + "'" } else { "" })

LOCAL_DOMAIN := env("LOCAL_DOMAIN", `grep '^LOCAL_DOMAIN=' config.env 2>/dev/null | cut -d'=' -f2- || echo 'example.familyds.net'`)


# Dockhand API base URL
API := env("DOCKHAND_API", "https://dockhand." + LOCAL_DOMAIN)


# Default git repository ID in Dockhand (override: DOCKHAND_REPO_ID=<id>)
REPO_ID := env("DOCKHAND_REPO_ID", "3")

# Path to stacks directory (resolved from repo root)
STACKS_DIR := justfile_directory() / "_stacks"

# Status prefixes (colored)
OK   := `printf '\033[32m✓\033[0m'`
FAIL := `printf '\033[31m✗\033[0m'`
WARN := `printf '\033[33m⚠\033[0m'`
SKIP := `printf '\033[36m⏭\033[0m'`

# [private] Resolve git stack name -> id
_stack-id name:
    @{{CURL}} -sf "{{API}}/api/git/stacks" | jq -r --arg n "{{name}}" '[.[] | select(.stackName==$n)][0].id // empty'

# [private] Check Dockhand health
_health:
    set -l resp ({{CURL}} -sf "{{API}}/api/health"); or begin; echo "{{FAIL}} Dockhand not reachable at {{API}}"; exit 1; end; echo "{{OK}} $resp"

# [private] Register ALL stacks from _stacks/ (use `register <name>` for a single stack)
_register-all repo_id="":
    #!/usr/bin/env fish
    echo "Scanning {{STACKS_DIR}} for stacks..."
    for dir in {{STACKS_DIR}}/*/
        set -l name (basename $dir)
        # Skip if no compose file
        test -f "$dir/compose.yaml"; or test -f "$dir/docker-compose.yml"; or continue
        just dockhand register $name "{{repo_id}}"
    end

# Register a stack in Dockhand (one-time, after deleting or adding new stack)
register name repo_id="":
    #!/usr/bin/env fish
    ## AUTO-DETECT REPOSITORY ID
    set -l target_repo "{{repo_id}}"
    if test -z "$target_repo" -o "$target_repo" = "REPO_ID"
        set -l repos ({{CURL}} -sf "{{API}}/api/git/repositories" 2>/dev/null; or echo '[]')
        set -l count (echo $repos | jq 'length' 2>/dev/null; or echo "0")
        if test "$count" = "1"
            set target_repo (echo $repos | jq -r '.[0].id')
        else if test "$count" -gt "1"
            echo "{{FAIL}} Multiple repositories found in Dockhand. Please specify repo_id explicitly: just dockhand register {{name}} <repo_id>"
            echo "Available repositories:"
            echo $repos | jq -r '.[] | "  [\(.id)] \(.name)"'
            exit 1
        else
            echo "{{FAIL}} No repositories found. Run bootstrap first: just dockhand bootstrap <url>"
            exit 1
        end
    end

    ## CHECK IF EXISTS
    set -l existing ({{CURL}} -sf "{{API}}/api/git/stacks" | jq -r --arg n "{{name}}" '[.[] | select(.stackName==$n)][0].id // empty' 2>/dev/null)
    test -n "$existing"; and begin; echo "{{SKIP}} {{name}} already registered (id: $existing)"; exit 0; end

    ## DETECT COMPOSE FILE
    set -l compose "{{name}}/compose.yaml"
    {{CURL}} -sf "{{API}}/api/git/repositories/$target_repo" >/dev/null 2>&1; or begin; echo "{{FAIL}} repo $target_repo not found"; exit 1; end

    ## REGISTER
    set -l payload (jq -n --arg n "{{name}}" --argjson r $target_repo --arg c "$compose" --arg e "{{name}}/.env" '{stackName:$n, repositoryId:$r, composePath:$c, envFilePath:$e, autoUpdate:true, autoUpdateSchedule:"daily", autoUpdateCron:"0 3 * * *", repullImages:true}')
    set -l resp ({{CURL}} -sf -X POST "{{API}}/api/git/stacks" -H 'Content-Type: application/json' -d "$payload" 2>/dev/null)
    or begin; echo "{{FAIL}} register {{name}}"; exit 1; end
    echo "{{OK}} {{name}} registered (id: "(echo $resp | jq -r '.id')")"

# List all git stacks, repositories, and credentials in Dockhand
list:
    just dockhand _list

# Show sync status of all registered stacks
status:
    just dockhand _list

# Show details for a specific git stack
info name:
    just dockhand _info {{name}}

# Deploy a specific stack by name
deploy name:
    just dockhand _deploy {{name}}

# Deploy all registered stacks
deploy-all:
    just dockhand _deploy-all

# Sync and deploy all stacks
sync-all:
    just dockhand _sync-all

# [private] List all git stacks and their status
_list:
    #!/usr/bin/env fish
    echo "Registries:"
    {{CURL}} -sf "{{API}}/api/registries" 2>/dev/null | jq -r '.[] | "  [\(.id)] \(.name) (\(.url))"' 2>/dev/null; or echo "  (none)"
    echo ""; echo "Credentials:"
    {{CURL}} -sf "{{API}}/api/git/credentials" 2>/dev/null | jq -r '.[] | "  [\(.id)] \(.name) (\(.authType))"' 2>/dev/null; or echo "  (none)"
    echo ""; echo "Repositories:"
    {{CURL}} -sf "{{API}}/api/git/repositories" 2>/dev/null | jq -r '.[] | "  [\(.id)] \(.name) -> \(.url) (\(.branch)) [\(.syncStatus // "?")]"' 2>/dev/null; or echo "  (none)"
    echo ""; echo "Stacks:"
    {{CURL}} -sf "{{API}}/api/git/stacks" 2>/dev/null | jq -r '.[] | "  [\(.id)] \(.stackName | . + " " * (20 - length)) [\(.syncStatus // "?")]"' 2>/dev/null; or echo "  (none)"

# [private] Show details for a specific git stack
_info name:
    #!/usr/bin/env fish
    set -l id (just dockhand _stack-id "{{name}}")
    test -z "$id"; and begin; echo "{{FAIL}} Stack '{{name}}' not found"; exit 1; end
    {{CURL}} -sf "{{API}}/api/git/stacks/$id" | jq -r '"Stack:       \(.stackName)\nID:          \(.id)\nRepo ID:     \(.repositoryId)\nCompose:     \(.composePath)\nSync status: \(.syncStatus // "?")\nSync error:  \(.syncError // "(none)")\nLast sync:   \(.lastSync // "never")\nLast commit: \(.lastCommit // "(none)")\nAuto update: \(.autoUpdate)"'
    echo ""; echo "Env vars:"
    {{CURL}} -sf "{{API}}/api/stacks/{{name}}/env" 2>/dev/null | jq -r '.variables[]? | "  \(.key)=" + (if .isSecret then (.value[:3] + "***") else (.value // "") end)' 2>/dev/null; or echo "  (none)"

# [private] Show env vars for a stack
_env stack:
    #!/usr/bin/env fish
    echo "Stack env vars:"
    {{CURL}} -sf "{{API}}/api/stacks/{{stack}}/env" 2>/dev/null | jq -r '.variables[]? | "  \(.key)=" + (if .isSecret then (.value[:3] + "***") else (.value // "") end)' 2>/dev/null; or echo "  (none)"
    echo ""; echo ".env file:"
    {{CURL}} -sf "{{API}}/api/stacks/{{stack}}/env/raw" 2>/dev/null | jq -r '.content // "(empty)"' 2>/dev/null | sed 's/^/  /'; or echo "  (not available)"

# [private] Show full unmasked env vars
_env-raw stack:
    {{CURL}} -sf "{{API}}/api/stacks/{{stack}}/env" 2>/dev/null | jq -r '.variables[]? | "\(.key)=\(.value)"' 2>/dev/null; or echo "(none)"

# [private] Set an env var on a stack (visible)
_set-env key value stack:
    #!/usr/bin/env fish
    set -l existing ({{CURL}} -sf "{{API}}/api/stacks/{{stack}}/env" 2>/dev/null; or echo '{"variables":[]}')
    set -l payload (echo $existing | jq --arg k "{{key}}" --arg v "{{value}}" '{variables: ([.variables[]? | select(.key != $k)] + [{key:$k, value:$v, isSecret:false}])}')
    {{CURL}} -sf -X PUT "{{API}}/api/stacks/{{stack}}/env" -H 'Content-Type: application/json' -d "$payload" >/dev/null
    and echo "{{OK}} {{stack}}: {{key}} set"; or echo "{{FAIL}} {{stack}}: {{key}} failed"

# [private] Set a secret env var on a stack (masked)
_set-secret key value stack:
    #!/usr/bin/env fish
    set -l existing ({{CURL}} -sf "{{API}}/api/stacks/{{stack}}/env" 2>/dev/null; or echo '{"variables":[]}')
    set -l payload (echo $existing | jq --arg k "{{key}}" --arg v "{{value}}" '{variables: ([.variables[]? | select(.key != $k)] + [{key:$k, value:$v, isSecret:true}])}')
    {{CURL}} -sf -X PUT "{{API}}/api/stacks/{{stack}}/env" -H 'Content-Type: application/json' -d "$payload" >/dev/null
    and echo "{{OK}} {{stack}}: {{key}} set (secret)"; or echo "{{FAIL}} {{stack}}: {{key}} failed"

# [private] Set secrets from a KEY=VALUE file (supports SOPS-encrypted files)
[no-cd]
_set-secrets-from file stack:
    #!/usr/bin/env fish
    set -l payload (sops -d --output-type dotenv {{file}} | jq -Rn '[inputs | select(length > 0 and (startswith("#") | not) and contains("=")) | capture("^(?<key>[^=]+)=(?<value>.*)$") | select(.value != "") | {key, value, isSecret: true}]')
    {{CURL}} -sf -X PUT "{{API}}/api/stacks/{{stack}}/env" -H 'Content-Type: application/json' -d (echo "$payload" | jq -c '{variables: .}') >/dev/null 2>&1
    and echo "{{OK}} "(echo "$payload" | jq 'length')" secret(s)"; or echo "{{FAIL}} load failed"

# [private] Load normal visible env vars from a KEY=VALUE file (e.g. .env)
[no-cd]
_load-env stack file:
    #!/usr/bin/env fish
    set -l payload (jq -Rn '[inputs | select(length > 0 and (startswith("#") | not) and contains("=")) | capture("^(?<key>[^=]+)=(?<value>.*)$") | select(.value != "") | {key, value, isSecret: false}]' < {{file}} | jq -c .)
    set -l existing ({{CURL}} -sf "{{API}}/api/stacks/{{stack}}/env" 2>/dev/null; or echo '{"variables":[]}')
    set -l merged (echo "$existing" | jq -c --argjson new "$payload" '
      .variables = (((if (.variables | type) == "array" then .variables else [.variables[]?] end) + (if ($new | type) == "array" then $new else [$new] end)) | group_by(.key) | map(last))
    ')
    {{CURL}} -sf -X PUT "{{API}}/api/stacks/{{stack}}/env" -H 'Content-Type: application/json' -d "$merged" >/dev/null 2>&1
    and echo "{{OK}} loaded "(echo "$payload" | jq 'length')" env var(s)" || echo "{{FAIL}} load failed"

# Sync + deploy a stack (auto-loads .env.secrets if found)
[no-cd]
sync name force="false":
    #!/usr/bin/env fish
    set -l id (just dockhand _stack-id "{{name}}" 2>/dev/null)
    if test -z "$id"
        {{CURL}} -sf "{{API}}/api/health" >/dev/null 2>&1; or begin; echo "{{FAIL}} Dockhand not reachable at {{API}}"; exit 1; end
        echo "{{FAIL}} Stack '{{name}}' not found — register with: just dockhand register {{name}}"
        exit 1
    end

    ## SECRETS
    set -l sf "{{STACKS_DIR}}/{{name}}/.secrets.env"
    test -f "$sf"; and begin; printf "{{name}}: secrets ... "; just dockhand _set-secrets-from "$sf" "{{name}}" 2>/dev/null | tail -1; end

    ## ENV VARS (Upload local .env variables to Dockhand API)
    set -l lf "{{STACKS_DIR}}/{{name}}/.env"
    if test -f "$lf"
        printf "{{name}}: env ... "
        set -l new_vars (jq -Rn '[inputs | select(length > 0 and (startswith("#") | not) and contains("=")) | capture("^(?<key>[^=]+)=(?<value>.*)$") | {key, value, isSecret: false}]' < "$lf" | jq -c .)
        set -l count (echo "$new_vars" | jq 'length')
        set -l existing ({{CURL}} -sf "{{API}}/api/stacks/{{name}}/env" 2>/dev/null; or echo '{"variables":[]}')
        set -l payload (echo "$existing" | jq -c --argjson new "$new_vars" '
          .variables = (((if (.variables | type) == "array" then .variables else [.variables[]?] end) + (if ($new | type) == "array" then $new else [$new] end)) | group_by(.key) | map(last))
        ')
        {{CURL}} -sf -X PUT "{{API}}/api/stacks/{{name}}/env" -H 'Content-Type: application/json' -d "$payload" >/dev/null 2>&1
        and echo "{{OK}} ($count variables uploaded)"; or echo "{{FAIL}}"
    end

    ## SYNC
    printf "{{name}}: sync ... "
    {{CURL}} -sf -X POST "{{API}}/api/git/stacks/$id/sync" >/dev/null 2>&1; or begin; echo "{{FAIL}}"; exit 1; end
    echo "{{OK}}"

    ## DEPLOY
    printf "{{name}}: deploy ... "
    set -l payload '{}'
    test "{{force}}" = "true"; and set payload '{"forceRecreate":true,"repullImages":true}'
    set -l resp ({{CURL}} -s -X POST "{{API}}/api/git/stacks/$id/deploy" -H 'Content-Type: application/json' -d "$payload" 2>&1)
    set -l err (echo $resp | jq -r '.error // empty' 2>/dev/null)
    if test -n "$err"; echo "{{FAIL}}"; echo "  $err"; exit 1; end
    echo "{{OK}}"

    ## RESULT CHECK
    if test -n (echo $resp | jq -r '.jobId // empty' 2>/dev/null)
        sleep 3
        set -l deploy_err ({{CURL}} -sf "{{API}}/api/git/stacks/$id" 2>/dev/null | jq -r '.syncError // empty')
        test -n "$deploy_err"; and echo "  {{WARN}} $deploy_err"
    end
    true

# [private] Sync + deploy all git stacks (auto-loads .env.secrets per stack)
_sync-all:
    #!/usr/bin/env fish
    just dockhand _health; or exit 1
    set -l stacks ({{CURL}} -sf "{{API}}/api/git/stacks"); or begin; echo "{{FAIL}} list stacks"; exit 1; end
    for row in (echo $stacks | jq -r '.[] | "\(.stackName)"')
        just dockhand sync "$row" 2>&1 | sed 's/^/  /'
    end

# Bootstrap Dockhand: add git repository and register all stacks
# Add credentials first via the UI, then get the ID with: just dockhand _list
# Usage: just dockhand bootstrap <repo-url> [credential-id]
bootstrap url cred_id="":
    #!/usr/bin/env fish
    just dockhand _health; or exit 1

    ## CHECK NOT ALREADY BOOTSTRAPPED
    set -l existing ({{CURL}} -sf "{{API}}/api/git/repositories" | jq 'length' 2>/dev/null)
    if test "$existing" != "0"
        echo "{{WARN}} Repository already configured — use: just dockhand _register-all"
        {{CURL}} -sf "{{API}}/api/git/repositories" | jq -r '.[] | "  [\(.id)] \(.name) -> \(.url)"'
        exit 0
    end

    ## ADD REPOSITORY
    set -l payload
    if test -n "{{cred_id}}"
        set payload (jq -n --arg u "{{url}}" --argjson c {{cred_id}} '{name:"containers-stack",url:$u,branch:"main",credentialId:$c}')
    else
        set payload (jq -n --arg u "{{url}}" '{name:"containers-stack",url:$u,branch:"main"}')
    end
    set -l resp ({{CURL}} -sf -X POST "{{API}}/api/git/repositories" -H 'Content-Type: application/json' -d "$payload" 2>/dev/null)
    or begin; echo "{{FAIL}} add repository — if private, add credentials in the UI first and pass the id: just dockhand bootstrap <url> <cred-id>"; exit 1; end
    set -l repo_id (echo $resp | jq -r '.id')
    echo "{{OK}} repository added (id: $repo_id)"

    ## REGISTER ALL STACKS
    just dockhand _register-all $repo_id

    ## INITIAL SYNC + DEPLOY
    just dockhand _sync-all

# [private] Deploy a specific stack by name
_deploy name:
    #!/usr/bin/env fish
    set -l id (just dockhand _stack-id "{{name}}" 2>/dev/null)
    if test -z "$id"
        {{CURL}} -sf "{{API}}/api/health" >/dev/null 2>&1; or begin; echo "{{FAIL}} Dockhand not reachable at {{API}}"; exit 1; end
        set -l n_repos ({{CURL}} -sf "{{API}}/api/git/repositories" | jq 'length' 2>/dev/null)
        test "$n_repos" = "0"; and echo "{{WARN}} No repositories configured — run: just dockhand bootstrap <url>"
        echo "{{FAIL}} Stack '{{name}}' not found — register with: just dockhand register {{name}}"
        exit 1
    end
    ## SECRETS
    set -l sf "{{STACKS_DIR}}/{{name}}/.secrets.env"
    test -f "$sf"; and begin; printf "{{name}}: secrets ... "; just dockhand _set-secrets-from "$sf" "{{name}}" 2>/dev/null | tail -1; end

    ## ENV VARS (Upload local .env variables to Dockhand API)
    set -l lf "{{STACKS_DIR}}/{{name}}/.env"
    if test -f "$lf"
        printf "{{name}}: env ... "
        set -l new_vars (jq -Rn '[inputs | select(length > 0 and (startswith("#") | not) and contains("=")) | capture("^(?<key>[^=]+)=(?<value>.*)$") | {key, value, isSecret: false}]' < "$lf" | jq -c .)
        set -l existing ({{CURL}} -sf "{{API}}/api/stacks/{{name}}/env" 2>/dev/null; or echo '{"variables":[]}')
        set -l payload (echo "$existing" | jq -c --argjson new "$new_vars" '
          .variables = (((if (.variables | type) == "array" then .variables else [.variables[]?] end) + (if ($new | type) == "array" then $new else [$new] end)) | group_by(.key) | map(last))
        ')
        {{CURL}} -sf -X PUT "{{API}}/api/stacks/{{name}}/env" -H 'Content-Type: application/json' -d "$payload" >/dev/null 2>&1
        and echo "{{OK}}"; or echo "{{FAIL}}"
    end

    printf "Deploying {{name}} ... "
    set -l resp ({{CURL}} -s -X POST "{{API}}/api/git/stacks/$id/deploy" 2>&1)
    set -l err (echo $resp | jq -r '.error // empty' 2>/dev/null)
    test -n "$err"; and begin; echo "{{FAIL}} $err"; exit 1; end
    echo "{{OK}}"

# [private] Deploy all git stacks
_deploy-all:
    #!/usr/bin/env fish
    set -l stacks ({{CURL}} -sf "{{API}}/api/git/stacks"); or begin; echo "{{FAIL}} list stacks"; exit 1; end
    for row in (echo $stacks | jq -r '.[] | "\(.id) \(.stackName)"')
        set -l parts (string split ' ' $row)
        printf "  %s ... " $parts[2]
        {{CURL}} -sf -X POST "{{API}}/api/git/stacks/$parts[1]/deploy" >/dev/null 2>&1
        and echo "{{OK}}"; or echo "{{FAIL}}"
    end

# [private] Post-restart recovery: re-register all stacks, sync, and deploy
_recover repo_id="":
    #!/usr/bin/env fish
    echo "=== Dockhand post-restart recovery ==="
    echo ""

    # Health check
    just dockhand health; or exit 1
    echo ""

    # Re-register all stacks (skips already-registered)
    echo "--- Re-registering stacks ---"
    just dockhand _register-all {{repo_id}}
    echo ""

    # Sync + deploy all
    echo "--- Syncing and deploying ---"
    just dockhand sync-all
    echo ""
    echo "{{OK}} Recovery complete"

# [private] Restart a stack (stop + deploy)
_restart stack:
    #!/usr/bin/env fish
    set -l id (just dockhand _stack-id "{{stack}}")
    test -z "$id"; and begin; echo "{{FAIL}} Stack '{{stack}}' not found"; exit 1; end
    printf "Restarting {{stack}} ... "
    {{CURL}} -sf -X POST "{{API}}/api/git/stacks/$id/stop" >/dev/null 2>&1; or true
    sleep 2
    {{CURL}} -sf -X POST "{{API}}/api/git/stacks/$id/deploy" >/dev/null 2>&1
    and echo "{{OK}}"; or echo "{{FAIL}}"

# [private] Add a container registry (for image scanning and updates)
_add-registry name url user="" pass="":
    #!/usr/bin/env fish
    just dockhand health; or exit 1
    set -l payload
    if test -n "{{user}}"
        set payload (jq -n --arg n "{{name}}" --arg u "{{url}}" --arg usr "{{user}}" --arg p "{{pass}}" '{name:$n, url:$u, username:$usr, password:$p}')
    else
        set payload (jq -n --arg n "{{name}}" --arg u "{{url}}" '{name:$n, url:$u}')
    end
    set -l resp ({{CURL}} -sf -X POST "{{API}}/api/registries" -H 'Content-Type: application/json' -d "$payload" 2>/dev/null)
    and echo "{{OK}} registry '{{name}}' added" \
    or begin; echo "{{FAIL}} failed to add registry '{{name}}'"; exit 1; end

# [private] Add a Git credential profile
_add-cred name auth_type="none" user="" pass_token="":
    #!/usr/bin/env fish
    just dockhand health; or exit 1
    set -l payload (jq -n --arg n "{{name}}" --arg t "{{auth_type}}" --arg u "{{user}}" --arg p "{{pass_token}}" '{name:$n, authType:$t, username:$u, password:$p}')
    set -l resp ({{CURL}} -sf -X POST "{{API}}/api/git/credentials" -H 'Content-Type: application/json' -d "$payload" 2>/dev/null)
    and echo "{{OK}} credential '{{name}}' added" \
    or begin; echo "{{FAIL}} failed to add credential '{{name}}'"; exit 1; end

# [private] Add a Git repository
_add-repo name url branch="main" cred_id="":
    #!/usr/bin/env fish
    just dockhand health; or exit 1
    set -l payload
    if test -n "{{cred_id}}"
        set payload (jq -n --arg n "{{name}}" --arg u "{{url}}" --arg b "{{branch}}" --argjson c {{cred_id}} '{name:$n, url:$u, branch:$b, credentialId:$c}')
    else
        set payload (jq -n --arg n "{{name}}" --arg u "{{url}}" --arg b "{{branch}}" '{name:$n, url:$u, branch:$b}')
    end
    set -l resp ({{CURL}} -sf -X POST "{{API}}/api/git/repositories" -H 'Content-Type: application/json' -d "$payload" 2>/dev/null)
    and echo "{{OK}} repository '{{name}}' added" \
    or begin; echo "{{FAIL}} failed to add repository '{{name}}'"; exit 1; end

# [private] Register stacks from _stacks/ (alias for register-all)
_add-stacks repo_id="":
    just dockhand _register-all "{{repo_id}}"

# [private] Set secrets from a file (alias for set-secrets-from, ordered to match README)
_load-secrets stack file:
    just dockhand _set-secrets-from {{file}} {{stack}}
