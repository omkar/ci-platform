# The build agent. The controller starts it over SSH and runs every
# pipeline step here.
FROM docker:29.10.1-cli AS docker-cli

FROM jenkins/ssh-agent:9.10.0-jdk21

# The Docker CLI with its Compose and Buildx plugins. There is no Docker
# daemon in this container: the CLI talks to the host's, through the
# socket that compose.yaml mounts.
COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/ /usr/local/libexec/docker/cli-plugins/

COPY entrypoint.sh /usr/local/bin/agent-entrypoint.sh
ENTRYPOINT ["agent-entrypoint.sh"]
