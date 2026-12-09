#!/usr/bin/env bash
# Write the baseline files into a checkout. Existing files are kept, never overwritten.
# Usage: files.sh <dir> --visibility public|private --owner <login> [--description <text>] [--name <repo>] [--codeowners "<handles>"]
# --codeowners: space-separated users or @org/team for CODEOWNERS. Default: the owner, which is only valid
# for a user account (an organization handle cannot be a code owner; create.sh enforces this).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
dir=${1:?usage: files.sh <dir> --visibility public|private --owner <login> [--description <text>] [--name <repo>] [--codeowners "<handles>"]}
shift
description="" name="" codeowners=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --visibility) visibility=$2;; --owner) owner=$2;; --description) description=$2;; --name) name=$2;;
    --codeowners) codeowners=$2;;
    *) echo "unknown arg $1" >&2; exit 64;;
  esac
  shift 2
done
: "${visibility:?--visibility required}" "${owner:?--owner required}"
[[ $visibility == public || $visibility == private ]] || { echo "visibility must be public or private" >&2; exit 64; }
[[ -d $dir ]] || { echo "no such directory: $dir" >&2; exit 66; }

# normalize_codeowners "<handles>": one line of "@user" / "@org/team", or a reason on stderr and return 1.
# Emails are refused on purpose: an address must never reach a tracked file. Same rule as create.sh.
normalize_codeowners() {
  local user_re='^@[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?$' out=() h words=()
  local team_re='^@[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?/[A-Za-z0-9][A-Za-z0-9._-]{0,99}$'
  read -r -a words <<<"$1"
  for h in ${words[@]+"${words[@]}"}; do
    [[ $h == @* ]] || h=@$h
    if [[ $h =~ $user_re || $h =~ $team_re ]]; then out+=("$h")
    else echo "invalid code owner '$h': use a user login or @org/team (no emails)" >&2; return 1
    fi
  done
  [[ ${#out[@]} -gt 0 ]] || { echo "code owners list is empty" >&2; return 1; }
  echo "${out[*]}"
}

# put PATH CONTENT-FILE: copy unless PATH already exists. Prints what it did.
put() {
  local rel=$1 src=$2
  if [[ -e $dir/$rel ]]; then echo "keep   $rel"; return 1; fi
  mkdir -p "$(dirname "$dir/$rel")"
  cp "$src" "$dir/$rel"
  echo "write  $rel"
}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

(cd "$here/assets/files" && command find . -type f -printf '%P\n') | sort | while read -r rel; do
  if [[ $rel == .github/workflows/security.yml && $visibility == public ]]; then
    cat "$here/assets/files/$rel" "$here/assets/files-public/dependency-review-job.yml" > "$tmp/security.yml"
    put "$rel" "$tmp/security.yml" || true
  else
    put "$rel" "$here/assets/files/$rel" || true
  fi
done

[[ -n $codeowners ]] || codeowners=@$owner
codeowners=$(normalize_codeowners "$codeowners") || exit 64
printf '* %s\n' "$codeowners" > "$tmp/CODEOWNERS"
put .github/CODEOWNERS "$tmp/CODEOWNERS" || true

if [[ $visibility == public ]]; then
  put .github/workflows/scorecard.yml "$here/assets/files-public/.github/workflows/scorecard.yml" || true
  {
    echo "# Security policy"
    echo
    echo "Please report vulnerabilities privately through GitHub: open the **Security** tab of this"
    echo "repository and choose **Report a vulnerability**. Do not open a public issue."
    echo
    echo "Only the latest commit on \`main\` is supported."
  } > "$tmp/SECURITY.md"
  sed "s/{{YEAR}}/$(date +%Y)/; s/{{OWNER}}/$owner/" "$here/assets/MIT-LICENSE.tmpl" > "$tmp/LICENSE"
  put LICENSE "$tmp/LICENSE" || true
else
  {
    echo "# Security policy"
    echo
    echo "This is a private repository. Report suspected vulnerabilities or leaked credentials to the"
    echo "code owners in \`.github/CODEOWNERS\` directly, not in an issue or PR description."
  } > "$tmp/SECURITY.md"
fi
put SECURITY.md "$tmp/SECURITY.md" || true

printf '# %s\n\n%s\n' "${name:-$(basename "$(cd "$dir" && pwd)")}" "$description" > "$tmp/README.md"
put README.md "$tmp/README.md" || true

# Turn the secret-scan hook on in this clone (only when the checkout has no hooksPath of its own).
if git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
  rc=0; current=$(git -C "$dir" config --get core.hooksPath) || rc=$?
  if (( rc > 1 )); then echo "cannot read core.hooksPath in $dir (rc=$rc); secret-scan hook NOT enabled" >&2; exit 70; fi
  if [[ -z $current ]]; then
    git -C "$dir" config core.hooksPath .githooks
    echo "config core.hooksPath=.githooks (pre-commit secret scan on)"
  elif [[ $current != .githooks ]]; then
    echo "keep   core.hooksPath=$current: add .githooks/pre-commit to it yourself" >&2
  fi
fi
