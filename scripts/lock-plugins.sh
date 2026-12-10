#!/bin/sh
# Works out every plugin the controller needs, dependencies included, and
# writes them with exact versions to jenkins/plugins.lock.txt.
#
# Run it after changing jenkins/plugins.txt or the Jenkins version in
# jenkins/Dockerfile, then review the diff of the lock file.
set -eu
cd "$(dirname "$0")/../jenkins"

base=$(sed -n 's/^FROM //p' Dockerfile | head -n 1)

docker run --rm -v "$PWD/plugins.txt:/plugins.txt:ro" "$base" \
    jenkins-plugin-cli --plugin-file /plugins.txt --no-download --list \
    | awk '/^Resulting plugin list:/ {on=1; next} on && NF==2 {print $1 ":" $2}' \
    | sort > plugins.lock.txt.new

if [ ! -s plugins.lock.txt.new ]; then
    rm -f plugins.lock.txt.new
    echo "No plugins were resolved. Nothing was changed." >&2
    exit 1
fi

{
    echo "# Written by scripts/lock-plugins.sh from plugins.txt. Do not edit."
    echo "# Resolved against $base."
    cat plugins.lock.txt.new
} > plugins.lock.txt
rm -f plugins.lock.txt.new
echo "Locked $(grep -vc '^#' plugins.lock.txt) plugins."
