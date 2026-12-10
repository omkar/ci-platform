#!/bin/sh
# Checks that the running platform is what the repo says it should be.
#
#   ./scripts/check.sh          check the platform that is running
#   ./scripts/check.sh --wipe   then delete its data, start it again, and
#                               check that it comes back exactly the same
set -eu
cd "$(dirname "$0")/.."

[ -f .env ] || { echo "No .env. Run ./scripts/init.sh first." >&2; exit 1; }
set -a
. ./.env
set +a
url=${JENKINS_URL:-http://localhost:8080/}
url=${url%/}
admin="$JENKINS_ADMIN_USER:$JENKINS_ADMIN_PASSWORD"
developer="developer:$JENKINS_DEVELOPER_PASSWORD"
nexus=${NEXUS_URL:-http://localhost:8081}
registry=${REGISTRY:-localhost:8082}
nexus_admin="admin:$NEXUS_ADMIN_PASSWORD"
ci="$REGISTRY_USER:$REGISTRY_PASSWORD"

failed=0
ok()   { echo "ok    $1"; }
fail() { echo "FAIL  $1"; failed=$((failed + 1)); }

# status USER:PASSWORD PATH -> the HTTP status of a GET. "-" means no sign-in.
status() {
    if [ "$1" = - ]; then
        curl -s -o /dev/null -w '%{http_code}' "$url$2"
    else
        curl -s -o /dev/null -w '%{http_code}' -u "$1" "$url$2"
    fi
}

# expect WHAT WANTED GOT
expect() {
    if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (wanted $2, got $3)"; fi
}

# Runs scripts/describe.groovy on the controller and prints its lines.
describe() {
    jar=$(mktemp)
    crumb=$(curl -s -c "$jar" -u "$admin" "$url/crumbIssuer/api/json" \
        | sed -n 's/.*"crumb":"\([^"]*\)".*/\1/p')
    curl -s -b "$jar" -u "$admin" -H "Jenkins-Crumb: $crumb" \
        --data-urlencode script@scripts/describe.groovy "$url/scriptText"
    rm -f "$jar"
}

# nexus_status USER:PASSWORD PATH -> the HTTP status of a GET on Nexus.
nexus_status() {
    if [ "$1" = - ]; then
        curl -s -o /dev/null -w '%{http_code}' "$nexus$2"
    else
        curl -s -o /dev/null -w '%{http_code}' -u "$1" "$nexus$2"
    fi
}

# Pushes a tiny image as the pipelines' account, the way a pipeline does.
push_as_ci() {
    work=$(mktemp -d)
    echo "pushed by scripts/check.sh" > "$work/marker"
    printf 'FROM scratch\nCOPY marker /marker\n' > "$work/Dockerfile"
    image="$registry/ci-platform-check:latest"
    result=1
    if docker build -q -t "$image" "$work" > /dev/null 2>&1 \
        && printf '%s' "$REGISTRY_PASSWORD" \
            | DOCKER_CONFIG="$work" docker login -u "$REGISTRY_USER" --password-stdin "$registry" > /dev/null 2>&1 \
        && DOCKER_CONFIG="$work" docker push -q "$image" > /dev/null 2>&1; then
        result=0
    fi
    docker image rm "$image" > /dev/null 2>&1 || true
    rm -rf "$work"
    return $result
}

# The agent connects a few seconds after the controller is up.
wait_for_agent() {
    for _ in $(seq 1 30); do
        describe | grep -q '^agent agent-1 .* online$' && return 0
        sleep 3
    done
    return 1
}

check() {
    echo "Sign-in"
    expect "a visitor who has not signed in is turned away" 403 "$(status - /api/json)"
    expect "a wrong password is refused" 401 "$(status "$JENKINS_ADMIN_USER:not-the-password" /api/json)"
    expect "the admin account signs in" 200 "$(status "$admin" /api/json)"

    echo "Roles"
    expect "developer can see the labtracker job" 200 "$(status "$developer" /job/labtracker/api/json)"
    expect "developer cannot read the job's settings" 403 "$(status "$developer" /job/labtracker/config.xml)"
    expect "developer cannot open Manage Jenkins" 403 "$(status "$developer" /manage/)"
    # Jenkins hides the store from an account that may not see it: a 404.
    expect "developer cannot see the stored credentials" 404 "$(status "$developer" /manage/credentials/store/system/domain/_/api/json)"
    expect "the admin account can" 200 "$(status "$admin" /manage/credentials/store/system/domain/_/api/json)"

    echo "Controller and agent"
    if wait_for_agent; then ok "agent-1 is connected"; else fail "agent-1 is connected"; fi
    described=$(describe)
    has() {
        if echo "$described" | grep -q "$2"; then ok "$1"; else fail "$1"; fi
    }
    has "the controller runs no builds itself" '^controller executors 0$'
    has "the labtracker job is there, one job per branch" '^job labtracker WorkflowMultiBranchProject '
    has "the rollback job is there" '^job labtracker-rollback WorkflowJob '
    has "the shared pipeline library is registered" '^library ci-platform at '
    has "developer may start a labtracker build" '^developer may build labtracker: true$'
    has "developer may not start a rollback" '^developer may build labtracker-rollback: false$'
    has "the admin account from jenkins.yaml exists" '^user admin$'
    if [ "$(echo "$described" | grep -c '^user ')" = 2 ]; then
        ok "the only other account that can sign in is developer"
    else
        fail "the only other account that can sign in is developer"
    fi

    echo "$described" | sed -n 's/^plugin //p' | sort > /tmp/ci-platform-installed.txt
    grep -v '^#' jenkins/plugins.lock.txt | sort > /tmp/ci-platform-locked.txt
    if diff /tmp/ci-platform-installed.txt /tmp/ci-platform-locked.txt > /dev/null; then
        ok "the installed plugins are exactly the ones in plugins.lock.txt"
    else
        fail "the installed plugins are exactly the ones in plugins.lock.txt"
        diff /tmp/ci-platform-installed.txt /tmp/ci-platform-locked.txt | head -n 20
    fi

    if docker compose exec -T -u jenkins agent docker version --format '{{.Server.Version}}' > /dev/null 2>&1; then
        ok "the agent can reach Docker"
    else
        fail "the agent can reach Docker"
    fi
    has "pipelines are told where the registry is" "^setting REGISTRY=$registry\$"
    has "pipelines can ask for the registry account" '^credential registry-ci scope GLOBAL$'
    has "no pipeline can ask for the agent's key" '^credential agent-ssh-key scope SYSTEM$'

    echo "Registry"
    expect "Nexus is up" 200 "$(nexus_status - /service/rest/v1/status/writable)"
    expect "the Docker repository is there" 200 "$(nexus_status "$nexus_admin" /service/rest/v1/repositories/docker/hosted/docker-hosted)"
    expect "a visitor who has not signed in cannot pull" 401 "$(curl -s -o /dev/null -w '%{http_code}' "http://$registry/v2/")"
    expect "the pipelines' account cannot manage Nexus" 403 "$(nexus_status "$ci" /service/rest/v1/security/users)"
    if push_as_ci; then ok "the pipelines' account can push an image"; else fail "the pipelines' account can push an image"; fi
}

check

if [ "${1:-}" = --wipe ]; then
    echo "Wipe and start again"
    before=$(describe)
    docker compose down --volumes > /dev/null 2>&1
    docker compose up -d --wait > /dev/null 2>&1
    wait_for_agent || true
    after=$(describe)
    if [ -n "$before" ] && [ "$before" = "$after" ]; then
        ok "after deleting its data, the platform came back exactly the same"
    else
        fail "after deleting its data, the platform came back exactly the same"
        echo "$before" > /tmp/ci-platform-before.txt
        echo "$after" > /tmp/ci-platform-after.txt
        diff /tmp/ci-platform-before.txt /tmp/ci-platform-after.txt | head -n 20 || true
    fi
    check
fi

if [ "$failed" -gt 0 ]; then
    echo "$failed check(s) failed."
    exit 1
fi
echo "All checks passed."
