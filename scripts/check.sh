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
