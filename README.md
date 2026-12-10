# ci-platform

A Jenkins delivery platform defined as code: a controller, a build
agent, a Nexus registry, and (soon) a shared pipeline library that
application repos call in a few lines. It runs on one machine with
Docker. Nothing is set up by clicking, so it can be deleted and brought
back the same with one command.

It is a reference environment, not a production install. The parts that
would be done differently in production are listed under
[What is lab-grade](#what-is-lab-grade). The first application on it is
[labtracker](https://github.com/omkar/labtracker).

## Start it

It needs Docker with Compose, `ssh-keygen`, and about 3 GB of memory for
Docker. Nexus is the heavy part.

The registry is Sonatype Nexus Repository, Community Edition. It refuses
every push and pull until its licence is accepted, so the platform
accepts it for you at startup. Read
[the licence](https://links.sonatype.com/products/nxrm/ce-eula) first.
To not accept it, set `NEXUS_ACCEPT_EULA=no` in `.env` before starting.

```
./scripts/init.sh                      # once: makes .env and the agent's key
docker compose up -d --build --wait
```

Then open:

- Jenkins at http://localhost:8080. Sign in as `admin` with
  `JENKINS_ADMIN_PASSWORD` from `.env`. There is a second account,
  `developer`, which can see jobs and start builds and nothing else.
- Nexus at http://localhost:8081. Sign in as `admin` with
  `NEXUS_ADMIN_PASSWORD` from `.env`. Published images are under Browse,
  in `docker-hosted`.

To check that what is running matches this repo:

```
./scripts/check.sh           # sign-in, roles, agent, job, plugins, registry
./scripts/check.sh --wipe    # then delete the data and check it comes back the same
```

CI runs both on every pull request, from a clean clone.

## What runs

| Container | What it does | Where |
| --- | --- | --- |
| `jenkins` | The controller. Schedules and records pipeline runs. Runs no builds itself | http://localhost:8080 |
| `agent` | Runs the pipeline steps. Has the Docker CLI | No screen. It shows under Nodes in Jenkins |
| `nexus` | Stores the images the pipelines publish | http://localhost:8081. The Docker registry itself is `localhost:8082` and has no screen |
| `nexus-setup` | Sets Nexus up at each start, then exits | No screen |

## How it is put together

| File | What it holds |
| --- | --- |
| `jenkins/Dockerfile` | The controller image: a pinned Jenkins LTS, the pinned plugins, and the settings below baked in |
| `jenkins/casc/jenkins.yaml` | Every setting: accounts, roles, the agent, credentials, and which jobs exist. Read at each start (Configuration as Code) |
| `jenkins/jobs/*.groovy` | The jobs, created at startup (Job DSL). None are made by hand |
| `jenkins/plugins.txt` | The plugins that were chosen, each at a pinned version |
| `jenkins/plugins.lock.txt` | Those plugins plus every dependency, at exact versions. This is what the image installs |
| `agent/Dockerfile` | The agent image: the Jenkins SSH agent plus the Docker CLI |
| `nexus/setup.sh` | Sets Nexus up through its API: the licence, the Docker repository, and the pipelines' account |
| `compose.yaml` | The containers, their network and their volumes |
| `scripts/init.sh` | Makes `.env` with random passwords, and the agent's key pair |
| `scripts/check.sh` | The checks above |

A few choices worth knowing:

- **The controller has zero executors.** A build that runs on the
  controller can read everything the controller holds, credentials
  included. Every step runs on the agent.
- **The settings live in the image, not in the data volume.** Jenkins
  reads `jenkins.yaml` from the image at each start, so the volume only
  holds history. Delete it and the same Jenkins comes back.
  `./scripts/check.sh --wipe` proves it.
- **The controller starts the agent over SSH.** The controller holds the
  private key, scoped so that no pipeline can ask for it. The agent only
  has the public half, and holds none of the controller's secrets.
- **Plugins are locked like any other dependency.** Plugin upgrades are
  the usual way a Jenkins breaks. To change one, edit `plugins.txt`, run
  `./scripts/lock-plugins.sh`, and review the lock file's diff in a pull
  request, where CI starts a controller on it before it merges.
- **Pipelines push with an account that can do nothing else.** Nexus
  has a `ci` account that can push and pull in the one Docker
  repository. Jenkins holds its password as the `registry-ci`
  credential and hands it to the single step that pushes, masked in the
  log. The Nexus admin password never reaches Jenkins.
- **An application never names the registry.** Jenkins sets `REGISTRY`
  for every step, so moving the registry is a change here and not in
  each application's pipeline.
- **It looks for changes instead of being told.** A Jenkins on a laptop
  can't receive GitHub webhooks, so the labtracker job scans the repo's
  branches every five minutes.

## What an application repo provides

The agent has the Docker CLI and no other tools, so nothing has to be
installed on it when an application changes its language or versions.
An application brings two things:

- A `Jenkinsfile` at the top of the repo.
- A `Dockerfile` with a `check` stage that holds its own lint, type and
  test tools. The pipeline runs the checks in that image, with the
  checkout mounted into it, then builds the app image from the same
  file.

Test results and coverage show on each run's page. The image is scanned
before it is published, and only the `main` branch publishes. The run
records the image's digest, which is what later stages deliver.

## Secrets

Passwords live in `.env` and the agent's key in `secrets/`. Git ignores
both, and `scripts/init.sh` makes them with values of their own on each
machine. `.env.example` lists the settings with placeholders. Nothing in
this repo is a real credential.

## What is lab-grade

These are fine on a laptop and wrong in production.

- **Builds use the host's Docker daemon** through its socket. A build
  can do anything on the host that Docker can. In production: short-lived
  agents that build images without a daemon or root.
- **One agent that lives forever.** In production agents are made per
  build and thrown away, so one build can't leave something behind for
  the next.
- **The agent's host key is not checked**, since both containers sit on
  one private Docker network.
- **Passwords reach the controller as environment variables.** In
  production they come from a secrets manager, and people sign in
  through single sign-on, not local accounts.
- **The registry is reached over plain HTTP** at `localhost:8082`, which
  Docker only allows for localhost. In production it sits behind TLS on
  a real hostname.
- **No backups and one controller.** The settings are safe in git, but
  run history lives in one volume.

## Status

Being built in small pull requests. Each piece ends with a check that
proves it works before the next one starts.

| Piece | State |
| --- | --- |
| Jenkins controller and agent as code | Done |
| Checks and image build | Done. The pipeline is labtracker's [Jenkinsfile](https://github.com/omkar/labtracker/blob/main/Jenkinsfile) for now |
| Image scan and publish to Nexus | Done |
| Promote to staging and production, and roll back | Not started |
| Shared pipeline library | Not started |
| Jenkins next to GitHub Actions | Not started |
