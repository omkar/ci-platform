#!/bin/sh
# Sets Nexus up after it starts: accepts the licence, makes the Docker
# repository, and makes the account the pipelines push with. It runs on
# every start and only does what is not already done.
set -eu

nexus=${NEXUS_URL:-http://nexus:8081}
api="$nexus/service/rest/v1"
admin="admin:$NEXUS_ADMIN_PASSWORD"

# call METHOD PATH [JSON] -> prints the HTTP status, body goes to /tmp/body
call() {
    if [ $# -ge 3 ]; then
        curl -s -o /tmp/body -w '%{http_code}' -u "$admin" -X "$1" \
            -H 'Content-Type: application/json' -d "$3" "$api$2"
    else
        curl -s -o /tmp/body -w '%{http_code}' -u "$admin" -X "$1" "$api$2"
    fi
}

# must WHAT STATUS WANTED...
must() {
    what=$1 got=$2
    shift 2
    for wanted in "$@"; do
        [ "$got" = "$wanted" ] && return 0
    done
    echo "Nexus setup failed: $what (HTTP $got)" >&2
    cat /tmp/body >&2 2> /dev/null || true
    exit 1
}

echo "Waiting for Nexus..."
for _ in $(seq 1 120); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' "$api/status/writable")" = 200 ] && break
    sleep 2
done
must "sign in as admin with NEXUS_ADMIN_PASSWORD" "$(call GET /security/users)" 200

# The free edition refuses every push and pull until its licence is
# accepted. This accepts it, and only when .env says to.
must "read the licence state" "$(call GET /system/eula)" 200
if grep -q '"accepted" *: *true' /tmp/body; then
    echo "Licence: already accepted."
elif [ "${NEXUS_ACCEPT_EULA:-no}" = yes ]; then
    accepted=$(sed 's/"accepted" *: *false/"accepted" : true/' /tmp/body)
    must "accept the licence" "$(call POST /system/eula "$accepted")" 200 204
    echo "Licence: accepted Sonatype's Community Edition licence,"
    echo "  https://links.sonatype.com/products/nxrm/ce-eula"
else
    echo "Nexus is running, but its licence has not been accepted, so it will" >&2
    echo "refuse every push and pull. Read it, then set NEXUS_ACCEPT_EULA=yes" >&2
    echo "in .env: https://links.sonatype.com/products/nxrm/ce-eula" >&2
    exit 1
fi

# A hosted Docker repository, reached on its own port (8082). Docker
# needs a registry at the top of a host and port, not under a path.
if [ "$(call GET /repositories/docker/hosted/docker-hosted)" = 200 ]; then
    echo "Repository: docker-hosted is there."
else
    must "create the docker-hosted repository" "$(call POST /repositories/docker/hosted '{
        "name": "docker-hosted",
        "online": true,
        "storage": {
            "blobStoreName": "default",
            "strictContentTypeValidation": true,
            "writePolicy": "ALLOW"
        },
        "docker": {"v1Enabled": false, "forceBasicAuth": true, "httpPort": 8082}
    }')" 201
    echo "Repository: made docker-hosted."
fi

# A role that can push and pull in that one repository, and the account
# that holds it. Pipelines use this account, never admin.
if [ "$(call GET /security/roles/ci-docker)" = 200 ]; then
    echo "Role: ci-docker is there."
else
    must "create the ci-docker role" "$(call POST /security/roles '{
        "id": "ci-docker",
        "name": "ci-docker",
        "description": "Push and pull images in docker-hosted. Nothing else.",
        "privileges": [
            "nx-repository-view-docker-docker-hosted-browse",
            "nx-repository-view-docker-docker-hosted-read",
            "nx-repository-view-docker-docker-hosted-add",
            "nx-repository-view-docker-docker-hosted-edit"
        ],
        "roles": []
    }')" 200
    echo "Role: made ci-docker."
fi

must "look up the pipelines' account" "$(call GET "/security/users?userId=$REGISTRY_USER")" 200
if grep -q "\"userId\" *: *\"$REGISTRY_USER\"" /tmp/body; then
    echo "Account: $REGISTRY_USER is there."
else
    must "create the pipelines' account" "$(call POST /security/users "{
        \"userId\": \"$REGISTRY_USER\",
        \"firstName\": \"Pipeline\",
        \"lastName\": \"Account\",
        \"emailAddress\": \"$REGISTRY_USER@example.invalid\",
        \"password\": \"$REGISTRY_PASSWORD\",
        \"status\": \"active\",
        \"roles\": [\"ci-docker\"]
    }")" 200
    echo "Account: made $REGISTRY_USER."
fi

echo "Nexus is set up."
