#!/bin/sh
# Lets the jenkins user use the host's Docker socket, then starts sshd
# the way the base image does.
set -eu

sock=/var/run/docker.sock
if [ -S "$sock" ]; then
    gid=$(stat -c %g "$sock")
    # The socket's group differs from host to host, so find or make a
    # group with that id and put jenkins in it.
    group=$(getent group "$gid" | cut -d: -f1 || true)
    if [ -z "$group" ]; then
        group=docker-host
        groupadd -g "$gid" "$group"
    fi
    usermod -aG "$group" jenkins
fi

exec setup-sshd "$@"
