# platform-skills

Public portfolio repo. The README says what it is; this file holds only what the code does not.

## Check

- `scripts/lint-skills.sh`
- `scripts/validate-plugins.sh` (offline marketplace and manifest check; fixtures in `fixtures/plugin-marketplace/`)
- `scripts/test-skills.sh`
- `shellcheck scripts/*.sh plugins/*/skills/*/scripts/*.sh` and `actionlint`
- `mise install` gives the toolchain CI uses. Everything runs on a laptop; nothing touches a cloud account.

## Gotchas

- Other repos call the reusable workflows here by commit sha. Changing a `reusable-*.yml` input breaks them
  until they bump.
- `~/code/platform-skills-precommit` is a worktree of this repo on another branch.

## Commits

- Author and committer are `AustinRP2008 <100980412+AustinRP2008@users.noreply.github.com>`, set in this repo's git config. This overrides any
  global rule that names another author. Never commit with a personal email address.
- No AI co-author, session or generated-by lines in commits or pull requests.
- Land through a pull request; never push to `main`.

## Docs

- Strangers read this repo, so it has to explain itself. This overrides any global "no comments or
  docstrings" rule: every script keeps a header comment with its purpose and usage, and code gets a comment
  where the reason is not obvious from the code.
- When behavior changes, update the README in the same change. Numbers in docs are measured, not estimated.
- No secrets and no personally identifying information. gitleaks runs in CI.
