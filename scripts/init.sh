#!/bin/sh
# Makes what the platform needs before its first start: a .env with
# passwords of its own, and the key pair the controller uses to start the
# agent. Safe to run again: it never replaces a value that is there.
set -eu
cd "$(dirname "$0")/.."

command -v ssh-keygen > /dev/null || {
    echo "ssh-keygen is needed to make the agent's key. It comes with OpenSSH." >&2
    exit 1
}

password() {
    # 24 letters and digits
    LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 24
}

# Adds NAME=value to .env unless NAME is already set there.
set_once() {
    grep -q "^$1=" .env || printf '%s=%s\n' "$1" "$2" >> .env
}

if [ ! -f .env ]; then
    echo "# Made by scripts/init.sh. Git ignores this file. See .env.example." > .env
    chmod 600 .env
    echo "Made .env"
fi
set_once JENKINS_ADMIN_USER admin
set_once JENKINS_ADMIN_PASSWORD "$(password)"
set_once JENKINS_DEVELOPER_PASSWORD "$(password)"

mkdir -p secrets
chmod 700 secrets
if [ ! -f secrets/agent_ssh_key ]; then
    ssh-keygen -q -t ed25519 -N '' -C 'jenkins controller to agent-1' -f secrets/agent_ssh_key
    # The controller's container user has to be able to read it.
    chmod 644 secrets/agent_ssh_key
    echo "Made secrets/agent_ssh_key"
fi
set_once AGENT_SSH_PUBLIC_KEY "\"$(cat secrets/agent_ssh_key.pub)\""

echo "Ready. Start the platform with: docker compose up -d --build --wait"
