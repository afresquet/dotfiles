# GitHub agent

A GitHub App (bot `valaxor[bot]`) that works on issues and PRs labelled
`agent` in every repo it's installed on. It runs on the Mac mini:
`github_agent.py` is the dispatcher, a systemd service running as the `agent`
user, and `github-agent.nix` is the module that configures it. This file
covers setting it up, using it, what a repo can expect from it, and running
it.

## How it works

1. A webhook delivery reaches the Mac through Tailscale Funnel
   (`https://alvaros-mac-mini.<tailnet>:8443/github-webhook`). The dispatcher
   checks its signature and queues the issue or PR.
2. A job reads the whole thread (comments, reviews, inline comments, and the
   agent's own PR for an issue), keeping only comments from people with write
   access and from `trustedBots`, and writes it to a context file. For an
   issue, it adds the issue's labels, milestone, parent, sub-issues and
   blockers, and numbers its checklist. While a blocker is open, it waits.
3. The **coordinator**, a read-only session of the coding agent (`coordinator.md`),
   decides whether to `ask`, `implement` or `skip`. It reviews source and
   available CI logs and leaves local reproduction and tests to the implementer.
4. For an issue, the plan is posted, and the agent waits until you add
   `agent:plan-approved`. Follow-ups on its PR, and PRs you label yourself,
   don't wait.
5. The **implementer** (`implementer.md`) makes the change on the branch
   `agent/issue-<n>`, or on the PR's own branch, and commits it.
6. The dispatcher pushes, opens or updates the PR, keeps the issue's
   checklist, and requests your review.

It comments only when it needs you: a plan to approve, a question, a
blocker or a failure. Everything else, a skip included, is silent, and the
code answers review comments. In an inline thread it replies only to a
question.

Only the dispatcher holds GitHub credentials. The two agents can't reach
GitHub.

## Using it

- **Start:** add `agent` to an issue or PR. Removing the label and adding it
  again forces a fresh run.
- **Answering questions:** the agent adds `agent:needs-info` while it waits.
  Answer in a comment, and it picks up from there.
- **Approving a plan:** add `agent:plan-approved` to the issue. That label
  stays on, so later rounds on the issue implement without stopping.
- **Feedback:** review its PR or comment on it, including inline comments.
  It answers an inline comment in its thread only if it asks a question.
- **Checklist:** in an issue body with `## Work` steps (`- [ ] …`), it ticks
  each step once a pushed commit of its branch completes it. It adds the
  decisions it takes to `## Decisions` as `- [x] <decision>: <why>.`, and
  strikes through the ones it replaces:
  `- [ ] ~~<decision>~~ Replaced by <what>: <why>.`. It never deletes an item
  and never appends shas; the merged PR links the commits. Ticking a box and
  the trailing `(abc1234)` of older ticks aren't news to it, whoever writes
  them. Any other edit to the body is.
- **Dependencies:** an issue blocked by an open issue waits, silently, and
  starts within the hour after the blocker closes.
- **Merging:** approve its PR. Once every Actions run on the approved commit
  has passed (waiting for them, including a build that waits on an
  environment approval, for up to a day), it squash-merges, using the PR
  title in the repo's commit style, and deletes the `agent/issue-<n>` branch.
  A failed run, a newer push, a draft, removal of the agent label or a
  withdrawn approval blocks the merge. The agent checks the current votes
  again after CI finishes. For dotfiles, both `push:Check` and
  `pull_request:Build` must succeed. Set `githubAgent.requiredWorkflows`
  by repository to require other workflows. Only an explicit empty list
  allows a merge with no runs.
- **Retries** happen during hourly reconciliation after roughly one, two
  and four hours. A changed thread or a fresh label resets the attempt count.
  A blocked item waits for feedback.
- **Base branch:** a comment containing `<!-- agent-base: <branch> -->` makes
  the work start from that branch instead of the default one. The PR still
  goes into the default branch, carrying that branch's commits with the
  fix: for a failed flake update, merging it lands the update.
- **Main moves:** after every push to a branch, open labelled PRs that target
  it and no longer merge are rebased. The implementer resolves any conflicts.
- **CI failures:** links to failed Actions runs in the thread are fetched,
  and the last 300 lines of each failed job's log go into the context.
- **Stopping:** close the item or remove the label. Its worktree and run logs
  are deleted.

## Setting it up

### The GitHub App

Create it under your account's Developer settings, then install it on the
repos it should work on. Being installed on a repo is the only allowlist.

| Repository permission | Access | Used for |
|---|---|---|
| Contents | Read and write | Clone, push, merge, delete branches |
| Issues | Read and write | Read threads, comment, labels |
| Pull requests | Read and write | Open PRs, reviews, inline replies, review requests, merge |
| Actions | Read | Failed job logs |
| Workflows | Read and write | Only to let it change `.github/workflows/` |
| Metadata | Read | Required |

Without the Workflows permission, a change to `.github/workflows/` fails to
push with "refusing to allow a GitHub App to create or update workflow". Any
change the agent makes to a workflow file runs on its `agent/**` branch with
that repo's secrets, so keep this in mind before granting it.

- **Webhook URL:** the Funnel address above.
- **Webhook secret:** the contents of `secrets/github-webhook.age`.
- **Events:** Issues, Issue comment, Pull request, Pull request review, Pull
  request review comment, Push.

Set `githubAgent.appId` in the host to the App ID.

### Credentials and switching agents

`meta.agent` sets the default for GitHub and Telegram. Override
`githubAgent.agent` in the Mac mini system config or `agentTelegram.agent`
in a home config to switch them independently. Use `claude`, `codex` or
`antigravity`. Clear any provider-specific `githubAgent.model` override
when switching.

GitHub runs as `agent`. Its GitHub App key (`github-agent.age`) and webhook
secret (`github-webhook.age`) are always provisioned by agenix. The active
provider also needs its own login, separate from the Telegram user's.

| Provider | GitHub credentials |
| --- | --- |
| `antigravity` | Run the login command below once. It uses `agy login --no-browser` and file storage under `/var/lib/github-agent/.gemini` because the daemon has no login keychain. |
| `codex` | `codex-agent-auth.age` seeds `/var/lib/github-agent/.codex/auth.json`. Codex refreshes that copy. Use the login command below to replace a stale login by device auth. |
| `claude` | Put the output of `claude setup-token` in `claude-agent-token.age` and redeploy to rotate it. |

After applying the system on the mini, run these from your terminal.
Start in `/tmp` so the service user can resolve its working directory
without a `getcwd` error. Use `login` only if needed for Antigravity or Codex.

```nu
cd /tmp
sudo -H -u agent /run/current-system/sw/bin/github-agent-auth status
sudo -H -u agent /run/current-system/sw/bin/github-agent-auth login
sudo -H -u agent /run/current-system/sw/bin/github-agent-auth check
```

`status` checks local credentials only. `check` makes one real model request
through the coordinator sandbox in a temporary Git repository. It does
not contact GitHub. Each Git step has a 10-second limit and the sandboxed
model probe has a 90-second limit. Failures report categories without
printing provider output. Jobs waiting for credentials retry during hourly
reconciliation. Check `journalctl -u github-agent` for daemon errors.

Antigravity runs inside sandbox-runtime. Its commands share access to the
active Google login. The other providers' state directories are denied.
On Linux, sandbox-runtime ignores individual Unix socket paths. The
coordinator keeps its blanket socket block. The implementer starts through
`socket-guard`, which applies Landlock before executing Antigravity.
The host needs Landlock ABI 9 or newer. A missing Nix socket or a failure
to apply the policy prevents the implementer from starting.

### Tailscale Funnel

The tailnet policy must grant `funnel` to the Mac mini, with HTTPS
certificates enabled. At boot, `github-agent-funnel.service` starts after
the dispatcher and Tailscale. It exposes only `/github-webhook` on port
8443 and follows dispatcher restarts.

### First deploy

The dispatcher and Funnel start automatically when the GitHub App key
and webhook secret are present. Starting the dispatcher can reconcile
GitHub issues even without Funnel. Keep both services stopped during
maintenance of `/var/lib/github-agent`. Check the `agent` account's
permissions, worktree paths, hooks and pending items before restarting.
Run the auth probe and verify filesystem, network and socket confinement.
Check the local listener and the App's webhook URL before accepting jobs.

## What a repo can expect

The agents follow the repo's AGENTS.md, CLAUDE.md and CONTRIBUTING.md. Rules
written for an assistant next to the owner are read for unattended use: the
issue counts as the request to commit, and commands it would hand over
(sudo, deploys, rebuilds) are listed in the PR body instead of run.

Verify both agents' Linux sandbox policies before allowing jobs:

- **Writes:** only under the repos and `~/.cache`. These variables point
  there: `XDG_CACHE_HOME`, `CARGO_HOME`, `GOPATH`, `GOCACHE`,
  `npm_config_cache`.
- **Git hooks and config:** the clone's `.bare/config` and `.bare/hooks`
  are read-only, so a dev shell can't install git hooks. The agent's
  environment sets `GITHUB_AGENT=1` so the repo can skip that (for example
  with `builtins.getEnv` under `--no-pure-eval`). The dispatcher never runs
  repo hooks.
- **Network:** only to `allowedDomains` (GitHub, the npm, PyPI, crates.io
  and Go registries, cache.nixos.org, `*.cachix.org`, and the FlakeHub API
  and archive hosts for pinned inputs). Add a repo's own hosts there.
- **Unix sockets:** the Antigravity implementer may connect to the Nix
  daemon and an existing `~/.cache/sccache/server.sock`. The guard pins
  those sockets at launch. A replacement needs a new session. Processes
  in the same Landlock domain can use their own sockets. Nix builds run
  through the host daemon outside the agent sandbox.
- **Hidden:** the secrets, your home directory and the coding agent's
  credentials.
- **Tools:** `PATH` has git, coreutils, ripgrep, jq, curl and Nix. Anything
  else comes from the repo's dev shell, or from `githubAgent.packages`.

Each session has `timeoutMinutes` (60) to finish. A cold first build
of a large Rust repo has to fit in that.

## Running it

- **Watching a session:** Run `github-agent-watch 'owner/repo#n'` on the Mini.
  The watcher uses sudo to read private transcripts as `agent`. Omit the
  argument for the latest session across repositories. Press q to quit and
  restart the watcher to follow a new phase or run.
- **Acting as the App yourself:** `valaxor <gh args>` runs gh as
  `valaxor[bot]` on the current repo (or `GH_REPO`), with a token that only
  covers issues and pull requests on that repo (labels, milestones,
  sub-issues, PR comments, reviews and edits; no code or workflows, so it
  can't push or merge). It decrypts `github-agent.age` with your own age identity
  (`VALAXOR_IDENTITY`, default `~/.ssh/id_ed25519`).
- **Logs:** `journalctl -u github-agent -u github-agent-funnel`.
- **Files:** clones live in `~agent/repos/<owner>/<repo>/`: `.bare`, `main`,
  and one `issue-<n>` / `pr-<n>` worktree per item. Each item's run logs
  (context, transcripts) live in `~agent/state/<owner>/<repo>/<n>/`.
- **Reconcile:** hourly and at startup, it queues every open labelled item,
  catching missed deliveries and downtime. It also deletes the worktrees and
  run logs of finished items. For repos the App no longer sees (deleted or
  uninstalled), it deletes their clone and logs once untouched for 24 hours.
- **Concurrency:** `githubAgent.concurrency` items at once (4 on the Mac
  mini). Each item runs its own coordinator and implementer, so that many
  agent sessions can run in parallel. They all draw on the same
  account's limits.
- **Memory:** on the Mini, the dispatcher and all its jobs share a 6 GiB
  RAM limit and 4 GiB of swap. Systemd starts reclaiming memory at 5 GiB.
  These limits exclude builds run by the Nix daemon.
