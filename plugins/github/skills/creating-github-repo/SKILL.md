---
name: creating-github-repo
description: Create a GitHub repository that is secure from its first commit - branch ruleset, secret scanning and push protection, CodeQL, Dependabot, private vulnerability reporting, read-only Actions token, SHA-pinned actions, a local pre-commit gitleaks hook, and free gitleaks/osv-scanner checks - using only GitHub Free features, and audit or harden existing repos against the same baseline. Use when someone asks for a new GitHub repo, wants branch protection or security scanning set up, asks whether a repo is compliant, or asks what changes between a public and a private repo on the free plan.
license: MIT
---

# Creating a GitHub repository

The repo is created with its controls already on: there is never a window where `main` is
unprotected or a secret could be pushed unnoticed. Every script is a dry run until `--apply`.
Only free-tier features are used; `references/free-tier-matrix.md` says what each control costs.

## 1. Interview
| Field | Allowed | Default / rule |
|---|---|---|
| `name` | lowercase letters, digits, `-`, `.`; 1-100 chars; a leading `.` only before a letter (`.github`, `.github-private`); never `.`, `..` or a name ending in `.git` | ask |
| `visibility` | `public`, `private` | ask, and explain the trade-off below before they choose |
| `description` | one line | ask |
| `approvals` | `1`-`6` | `1`; every PR needs a code owner's approval (see Who can merge) |

**Public vs private on GitHub Free** (say this before they pick):
- Public gets everything free: an enforced ruleset on `main`, secret scanning with push protection,
  CodeQL, dependency review, private vulnerability reporting and OpenSSF Scorecard.
- Private on Free cannot enforce anything on `main` (rulesets and branch protection return
  `403 Upgrade to GitHub Pro`) and has no secret or code scanning. The skill compensates with
  gitleaks and osv-scanner in Actions, which report on every PR but cannot block a merge, and
  those minutes come out of the account's monthly included Actions compute.
- Nothing identifying goes into a public repo: commits use the account's noreply address.
- Both get the local pre-commit secret scan below; on a private repo it is the only control that
  stops a secret before it leaves the machine.

## 2. Plan (dry run)
```bash
${CLAUDE_SKILL_DIR}/scripts/create.sh --name <name> --visibility public --description "<text>" [--approvals 1]
```
Prints every control with its status for that visibility (`enforced`, `compensated`, `unavailable`)
and the exact API calls. Show the user the table and the `unavailable` lines.

## 3. Create
Same command plus `--apply`. It creates the repo, pushes the baseline commit (README, LICENSE for
public, SECURITY.md, CODEOWNERS, dependabot.yml, security workflow), then runs `harden.sh --apply` and
`audit.sh`. Report the audit output verbatim; a `DENY` line means the repo is not done.

`create.sh` is the only way a repo is created. Never run `gh repo create`, the API or the web UI
directly, not even for a scratch or private repo: a repo made that way has no SECURITY.md,
CODEOWNERS or security workflow, allows merge commits and mutable action tags, and has Dependabot
security updates off. If one already exists, take it through Existing repos before any other work.

## Existing repos
1. Open a PR with the baseline files: `scripts/files.sh <checkout> --visibility <v> --owner <login> [--codeowners "<handles>"]`
   (existing files are kept). `--codeowners` takes space-separated users or `@org/team`; without it the owner
   is the code owner, which is only valid for a user account. An organization handle is not a valid code
   owner (CODEOWNERS would silently request no review), so for an organization-owned repo always pass
   `--codeowners`. Emails are refused. Wait for its `gitleaks` and `osv-scanner` checks to go green.
2. `scripts/harden.sh <owner>/<repo> [--approvals N] [--require-check NAME ...]` then `--apply`.
   Add the repo's own CI job names with `--require-check`. This turns on the dependency graph, so
   re-run the PR's `dependency-review` job (it returns 403 Forbidden until then), then merge the PR.
3. `scripts/audit.sh <owner>/<repo>`: read-only, exit 1 on any DENY, exit 3 when a control could not be read
   (UNKNOWN is not a pass). Safe to run any time (drift check). The license is read from the license
   endpoint (`repos/OWNER/REPO/license`: 404 means none, any other failure means UNKNOWN), never from the
   repo listing, whose `licenseInfo` reads empty even when a license exists.

## Pre-commit secret scan (every repo, every clone)
`.githooks/pre-commit` runs gitleaks on the staged changes (a local `gitleaks`, else the same pinned
image as `security.yml` through docker) and refuses the commit on a finding **and** when the scan
cannot run. Git does not carry hooks across clones, so each clone needs it switched on once:
```bash
git config core.hooksPath .githooks
```
`files.sh` does this for the checkout it writes into. After `create.sh --apply`, clone the repo and
run the line above (or `files.sh <clone> ...`, which keeps existing files). Before the first push of
existing code, scan its whole history: `docker run --rm -v "$PWD:/repo:ro" <image from security.yml> git --redact /repo`.
`audit.sh` denies a repo without `.githooks/pre-commit`; it cannot see whether a clone enabled it.

## Who can merge
Only code owners (the handles in `.github/CODEOWNERS`):
- The ruleset requires a code owner's approval on every PR, re-requested after any new push.
- GitHub never lets an author approve their own PR, so repo admins get one bypass: merging their
  own PR through the PR (`gh pr merge --admin`), never a direct push.
- Every collaborator on a personal-account repo has write access and could merge an approved PR, so
  the audit denies any collaborator who is not a code owner. Contributors work from forks.

## Rules
- Never create a repo outside `create.sh`, and never call a repo done while `audit.sh` prints a `DENY`.
- Never weaken a control to make something merge; fix the change, or record an exception in the PR.
- Never widen the bypass beyond `admin` + `pull_request` mode, and never add a non-code-owner collaborator.
- Never paste a token or secret into a file, flag or issue; gitleaks runs on full history.
- Never commit with `--no-verify` to get past the secret scan; a false positive goes in `.gitleaksignore`
  by fingerprint, recorded in the PR.
- Do not delete repos; the token used here should not have `delete_repo`.
