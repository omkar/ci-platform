# ci-platform

A Jenkins delivery platform defined as code: the controller, its build
agent, a Nexus registry and a shared pipeline library that application
repos call in a few lines. It runs on one machine with Docker, and is
built to be thrown away and brought back with one command.

It is a reference environment, not a production install. The first
application on it is [labtracker](https://github.com/omkar/labtracker).

## Status

Being built in small pull requests, one piece at a time. Each piece ends
with a check that proves it works before the next one starts.

| Piece | State |
| --- | --- |
| Jenkins controller and agent as code | Not started |
| Checks and image build | Not started |
| Image scan and publish to Nexus | Not started |
| Promote to staging and production, and roll back | Not started |
| Shared pipeline library | Not started |
| Jenkins next to GitHub Actions | Not started |

## Secrets

Passwords and tokens live in a `.env` file that git ignores. Copy
`.env.example` to `.env` and fill in your own values. Nothing in this
repo is a real credential.
