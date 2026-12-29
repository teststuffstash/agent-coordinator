# agent-coordinator

The homelab agent platform's **coordinator image**. One small repo, one responsibility: build and
publish the container the *coordinator* runs in. Design + operation live in the
[homelab repo](https://github.com/teststuffstash/homelab) (`agents/coordinator/`); this repo only
produces the artifact — the sibling of [`agent-runtime`](https://github.com/teststuffstash/agent-runtime)
(which builds the *worker* image, `agent-base`).

## Why its own repo

Same reason as `agent-runtime`: the image needs a build-and-publish pipeline (docker → registry.teststuff.net,
versioned, Renovate). Bolting that onto the homelab IaC monorepo would mean path filters and "what
does this push build/deploy?" rules on a repo that otherwise just applies Tofu/Ansible. Here the rule
is trivial: **every push to `master` builds**. homelab is the *consumer* — `agents/coordinator-session.sh`
references the image by tag.

## `coordinator`

`FROM node:22-bookworm-slim` + the **Claude Code CLI** (`@anthropic-ai/claude-code`) and the tools the
coordinator runbook needs: `kubectl` (talks to the cluster via the pod's ServiceAccount), `gh` + `git`
(read/label issues, open/merge PRs), `python3` + `jq` (the budget estimator + JSON), and the **Codex
CLI** (`@openai/codex`) + `agent-codex` (the worker's headless seam) for the codex harness — the
reviewer and coordinator ride the agent-gateway's codex rail when it admits them there (homelab
`gateway/specs/endpoints/sessions.md`) — and the **opencode** and **goose** CLIs, the two harnesses
for openai-dialect models, so the OpenCode Go rail can take these pods as well (homelab#4659). It bakes **no**
homelab content — the brief, launchers, and estimator are cloned at runtime from homelab, so the
coordinator always runs the current main.

Auth is the operator's **Claude subscription**: a `claude setup-token` OAuth token mounted as
`CLAUDE_CODE_OAUTH_TOKEN` (the launcher wires this; the image just pre-seeds onboarding). The image
deliberately does **not** carry `ANTHROPIC_API_KEY` — it would take auth precedence over the token.

## Versioning

The image tag is **content-addressed by the files in `coordinator/`** in a local build: `YYYY-MM-DD-<hash8>`; CI tags
`YYYY.M.D-g<git sha>`.
`:latest` tracks `master`. `claude` (npm) and `kubectl` are pinned to homelab's **version-set stamp**
(`version-sets/devbox.lock`, stamped weekly by homelab's devbox-update — homelab#2014): the same
claude-code the worker image runs, kubectl bounded to the fleet minor; the build reads the stamp from
homelab master (build ARGs, or the Dockerfile's own `ADD` when they are empty). `codex` is pinned to
the worker image's lock instead (agent-runtime `agent-base/devbox.lock`, `codex@latest`), and
`agent-codex` is `ADD`ed from agent-runtime master, so a coordinator codex ride runs the worker's CLI
and seam. `opencode` and `goose` are pinned to the same lock (`opencode@latest`, `goose-cli@latest`):
each is fetched as its upstream release binary of that version, and the build fails when
`--version` prints another. ⚠️ `gh` (apt) still
installs at `@latest`, so the *content* can drift without a Dockerfile change.

## Build

```sh
bash scripts/build-image.sh             # build only (needs docker)
PUSH=true bash scripts/build-image.sh   # build + push (after `docker login registry.teststuff.net`)
```

CI does this on every push to master (`.github/workflows/build-image.yaml`), on the self-hosted
`homelab-ephemeral` ARC runner, pushing to the homelab registry `registry.teststuff.net` with the
`REGISTRY_PUSH_TOKEN` repo secret (a row in homelab `scripts/github-secrets-sync.sh`).

## Never on ghcr

The image carries the Claude Code binary, which is proprietary, so it is not published to a public
package. The homelab registry is reachable from the LAN only; nodes pull from it anonymously.
