# ci-platform

A Jenkins delivery platform defined as code: a controller, a build
agent, a Nexus registry, and a shared pipeline library that application
repos call in a few lines. It runs on one machine with
Docker. Nothing is set up by clicking, so it can be deleted and brought
back the same with one command.

It is a reference environment, not a production install. The parts that
would be done differently in production are listed under
[What is lab-grade](#what-is-lab-grade). The first application on it is
[labtracker](https://github.com/omkar/labtracker).

## How a change travels

```mermaid
flowchart LR
    dev["A commit"] --> repo["labtracker on GitHub"]
    lib["ci-platform on GitHub<br/>the pipeline library"]

    subgraph machine["One machine running Docker"]
        controller["Jenkins controller<br/>schedules, runs no builds"]
        agent["Build agent<br/>Docker CLI only"]
        nexus[("Nexus registry")]
        staging["Staging<br/>localhost:8001"]
        prod["Production<br/>localhost:8002"]
    end

    repo -- "looked at every 5 minutes" --> controller
    lib -- "fetched at the start of each run" --> controller
    controller -- "starts over SSH" --> agent
    agent -- "publishes the image" --> nexus
    nexus -- "pulled by digest" --> staging
    nexus -- "same digest, once approved" --> prod
```

On every branch the agent runs these, each in a container:

| Stage | What happens |
| --- | --- |
| Checkout | The commit under test |
| Prepare | The check image from the application's Dockerfile, and a throwaway Postgres |
| Check and build | Lint, types, tests with a coverage floor, and the image build, side by side |
| Scan | The image and the locked dependencies, for known vulnerabilities |

On `main` it goes on:

| Stage | What happens |
| --- | --- |
| Publish | The image goes to Nexus and the run records its digest |
| Deploy to staging | Staging starts on that digest and a smoke test asks it for its pages |
| Approve | An administrator looks at staging and says yes. No agent is held meanwhile |
| Deploy to production | Production starts on the same digest. If it fails its checks it goes back to the image it had |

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
  `developer`, which can see jobs and start labtracker builds and
  nothing else.
- Nexus at http://localhost:8081. Sign in as `admin` with
  `NEXUS_ADMIN_PASSWORD` from `.env`. Published images are under Browse,
  in `docker-hosted`.
- labtracker's staging at http://localhost:8001 and production at
  http://localhost:8002, once a run on its `main` branch has delivered
  them.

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
| `jenkins/init.groovy.d/` | Applies the settings once more after Jenkins has loaded its jobs, so a job added here shows up on the first start and not the second |
| `vars/*.groovy` | The shared pipeline library: the pipelines themselves, which an application's Jenkinsfile calls by name |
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
- **Waiting for a person holds no agent.** A run that waits for approval
  gives its agent back first and asks for one again to deploy.
- **Production is a decision for an administrator.** The `developer`
  account can start a build and cannot approve a deploy to production or
  start a rollback.
- **A newer run overtakes an older one.** Deploys to one environment run
  one at a time, and a run that a newer one has passed is ended, so an
  environment is never given older code after newer.

## The pipeline library

The pipeline is not written in each application. It is in `vars/` here,
and an application's whole `Jenkinsfile` is a call to it:

```groovy
@Library('ci-platform') _

pythonServicePipeline(
    image: 'labtracker',
    pythonVersion: '3.12',
    coverageFloor: 90,
    healthPath: '/health',
)
```

| Setting | What it does | Default |
| --- | --- | --- |
| `image` | The image's name, in the registry and in the deploy locks | Required |
| `pythonVersion` | Handed to the Dockerfile as `PYTHON_VERSION` | `3.12` |
| `coverageFloor` | The tests fail below this percentage | `90` |
| `healthPath` | The page a deploy asks first | `/health` |

A setting it does not know, or a value that is not plainly a name, a
version, a number or a path, fails the run with a line saying which.

Jenkins fetches the library from this repo's `main` at the start of each
run. A change to the pipeline is one pull request here and reaches every
application on its next run. The scanner versions, for one, are pinned
in the library and nowhere else. To try a change before it merges, a
branch of the application can ask for a branch of the library:
`@Library('ci-platform@my-branch') _`.

`rollbackPipeline(image: 'labtracker')` is the second pipeline in it,
called from the application's `Jenkinsfile.rollback`.

## What an application repo provides

The agent has the Docker CLI and no other tools, so nothing has to be
installed on it when an application changes its language or versions.
An application brings:

- A `Jenkinsfile` at the top of the repo, as above.
- A `Dockerfile` with a `check` stage that holds its own lint, type and
  test tools: `ruff`, `mypy`, and `pytest` with `pytest-cov` and
  `pytest-xdist`. The pipeline runs the checks in that image, with the
  checkout mounted into it, then builds the app image from the same
  file. Tests that need a database find a throwaway Postgres in
  `TEST_DATABASE_URL`.
- A `requirements.txt` with every package at an exact version, which
  the dependency scan reads.
- A `compose.staging.yaml` and a `compose.prod.yaml` that run the app on
  the image named in one variable, and a `scripts/deploy.sh` that starts
  one of them on an image and checks that it answers. The pipeline
  passes it `staging` or `prod` and the image's digest, and sets
  `HEALTH_PATH`.
- A `Jenkinsfile.rollback`, two lines, for the rollback job.

Test results and coverage show on each run's page. The image is scanned
before it is published, and only the `main` branch publishes. The run
records the image's digest, which is what later stages deliver.

## Delivery

A run on `main` carries one image, named by its digest, through these
steps:

1. **Staging.** The stack starts on the image and a smoke test asks it
   for its pages. A failure stops the run and leaves staging as it is,
   to be looked at.
2. **Approval.** The run waits, up to a day, for an administrator to
   press "Deploy to production" on its page. Staging is there to look at
   first.
3. **Production.** The stack starts on the same digest and the same
   smoke test runs. If it fails, production goes back to the image it
   had and the run fails.

To put an environment back on an earlier image later, run the
`labtracker rollback` job with the environment and the image's digest.
Every run on `main` shows the digest it published. Nothing is rebuilt:
the image is one that was already checked, scanned and published.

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
- **The library is trusted and follows `main`.** Its code runs outside
  the sandbox that holds a Jenkinsfile in, so whoever can change this
  repo's `main` can change what every pipeline does. In production that
  branch is protected and reviewed, and applications pin the library to
  a released tag and move to a new one on purpose.
- **Passwords reach the controller as environment variables.** In
  production they come from a secrets manager, and people sign in
  through single sign-on, not local accounts.
- **The registry is reached over plain HTTP** at `localhost:8082`, which
  Docker only allows for localhost. In production it sits behind TLS on
  a real hostname.
- **No backups and one controller.** The settings are safe in git, but
  run history lives in one volume.
- **Staging and production are two Compose stacks on the build
  machine**, started through the same Docker socket. In production they
  are separate places that the build agent can't reach into, and a
  deploy is a request to them, not a command run on them.
- **One registry account pushes and pulls.** In production the deploy
  would pull with an account that can't push.
- **A rollback changes the image and nothing else.** There is no
  database migration to undo here. With one, the schema has to stay
  usable by the image before it.

## A two-minute tour

With the platform up and labtracker's `main` built once:

1. Open Jenkins, then `labtracker`, then `main`. The last run shows its
   stages, its test report, its coverage, and the digest it published.
2. Change a line in labtracker and push to `main`. Within five minutes a
   run starts by itself. Press "Scan Multibranch Pipeline Now" on the
   `labtracker` page if you would rather not wait.
3. Watch lint, types, tests and the image build run side by side, then
   the two scans, then the publish. It takes under a minute.
4. The run puts the image on staging and stops at Approve. Open
   http://localhost:8001 and look.
5. Sign in as `developer` and try to approve: Jenkins refuses. Sign in
   as `admin` and press "Deploy to production". http://localhost:8002
   now runs the same digest.
6. Open Nexus, then Browse, then `docker-hosted`. The image is there
   under the commit and the digest the run recorded.
7. Run `labtracker rollback` with `prod` and the digest from an earlier
   run. Production is back on it in seconds, and nothing was rebuilt.
8. Run `./scripts/check.sh --wipe`. It deletes all of Jenkins's and
   Nexus's data and shows the platform coming back the same.

## At company scale

The shape stays: pipelines in a library, settings in git, one image
checked once and promoted by digest, a person between staging and
production. What changes is everything under "What is lab-grade", plus
these.

- **More than one controller.** One Jenkins for every team becomes the
  thing nobody dares upgrade. Teams or groups of teams get a controller
  each, and something manages them together: their versions, their
  plugins, their settings. CloudBees CI is the commercial answer, with
  an operations center over many controllers. The open-source route is
  the same `jenkins.yaml` and plugin lock applied to each controller
  from one repository.
- **Agents made per build.** On Kubernetes or cloud machines, each
  build gets a fresh agent that is deleted afterwards. That removes the
  shared Docker socket and what one build can leave for the next, and
  it lets the number of builds running follow the work.
- **Sign-in and roles from the company directory.** Single sign-on,
  with roles given to groups and not to named accounts, and a record of
  who approved each deploy.
- **Secrets from a secrets manager**, short-lived where the target
  allows it, so that a pipeline holds a credential for minutes.
- **Told, not asking.** Webhooks start a run within seconds of a push.
  Looking every five minutes is for a laptop.
- **The library is released.** It has its own tests and versions.
  Applications pin a version and move up on purpose, so a change to the
  pipeline cannot break every team at once.
- **Registries per stage.** An image is promoted from a build registry
  to a release registry, and production can only pull from the second.
  Images are signed, and the deploy checks the signature.
- **Somewhere real to deploy to.** Environments are their own clusters
  or accounts. The pipeline asks them to run a digest and does not hold
  the keys to do more.
- **It is watched and backed up.** Queue time, build time and failure
  rate are measured, and the controller's data is backed up and the
  restore is practised.

## Status

Being built in small pull requests. Each piece ends with a check that
proves it works before the next one starts.

| Piece | State |
| --- | --- |
| Jenkins controller and agent as code | Done |
| Checks and image build | Done |
| Image scan and publish to Nexus | Done |
| Promote to staging and production, and roll back | Done |
| Shared pipeline library | Done. labtracker's [Jenkinsfile](https://github.com/omkar/labtracker/blob/main/Jenkinsfile) is one call to it |
| Jenkins next to GitHub Actions | Done. See labtracker's [comparison](https://github.com/omkar/labtracker/blob/main/docs/jenkins-vs-actions.md) |
