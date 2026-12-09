#!/usr/bin/env bash
# Read-only audit of a repo against the baseline. Exit 1 on any DENY, 3 when a control could not be read
# (UNKNOWN: for example the license endpoint failed with something other than 404), 0 clean.
# Usage: audit.sh <owner>/<repo> [--dump-state FILE]   |   audit.sh --state FILE
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
state="" dump="" repo=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --state) state=$2; shift;; --dump-state) dump=$2; shift;;
    -*) echo "unknown arg $1" >&2; exit 64;;
    *) repo=$1;;
  esac
  shift
done
[[ -n $repo || -n $state ]] || { echo "usage: audit.sh <owner>/<repo> | --state FILE" >&2; exit 64; }

# get PATH: JSON body, or null when the API refuses (404, 403 on Free private repos).
get() { local out; out=$(gh api "$1" 2>/dev/null) && [[ -n $out ]] && printf '%s' "$out" || printf 'null'; }
exists() { gh api --silent "$1" >/dev/null 2>&1 && echo true || echo false; }
# license_status PATH: the license endpoint is the reliable reading (the repo listing licenseInfo reads empty
# even when a license exists). 200 -> present, 404 -> absent, any other failure -> unknown (never absent).
license_status() {
  local out
  if out=$(gh api "$1" 2>&1); then echo present
  elif [[ $out == *"HTTP 404"* ]]; then echo absent
  else echo unknown; fi
}

if [[ -z $state ]]; then
  r=repos/$repo
  repo_json=$(get "$r")
  [[ $repo_json != null ]] || { echo "cannot read $repo" >&2; exit 2; }
  # REST returns the merge settings only to tokens that can push. A read-only token gets them from
  # GraphQL; if that fails too they stay null and the policy denies them as unreadable.
  if [[ $(jq '.allow_merge_commit == null or .delete_branch_on_merge == null' <<<"$repo_json") == true ]]; then
    # shellcheck disable=SC2016 # $o/$n are GraphQL variables, not shell
    gq=$(gh api graphql -F o="${repo%%/*}" -F n="${repo#*/}" \
      -f query='query($o:String!,$n:String!){repository(owner:$o,name:$n){mergeCommitAllowed deleteBranchOnMerge}}' \
      -q '.data.repository' 2>/dev/null) || gq=null
    [[ -n $gq ]] || gq=null
    repo_json=$(jq -c --argjson g "$gq" 'if $g == null then . else
      .allow_merge_commit //= $g.mergeCommitAllowed | .delete_branch_on_merge //= $g.deleteBranchOnMerge end' <<<"$repo_json")
  fi
  rulesets='[]'
  ids=$(get "$r/rulesets" | jq -r 'if type == "array" then .[].id else empty end')
  for id in $ids; do rulesets=$(jq -c --argjson x "$(get "$r/rulesets/$id")" '. + [$x]' <<<"$rulesets"); done
  files='{}'
  for f in SECURITY.md LICENSE .githooks/pre-commit .github/CODEOWNERS .github/dependabot.yml .github/workflows/security.yml .github/workflows/scorecard.yml; do
    files=$(jq -c --arg f "$f" --argjson e "$(exists "$r/contents/$f")" '. + {($f): $e}' <<<"$files")
  done
  # Code owners: user handles in CODEOWNERS (teams cannot exist on a personal account). Missing file -> [].
  owners_raw=$(gh api -H 'Accept: application/vnd.github.raw' "$r/contents/.github/CODEOWNERS" 2>/dev/null) || owners_raw=""
  codeowners=$(printf '%s\n' "$owners_raw" | sed 's/#.*//' | tr -s ' \t' '\n' | sed -n 's/^@\([A-Za-z0-9-]*\)$/\1/p' | sort -u | jq -Rsc 'split("\n") | map(select(. != ""))')
  state=$(mktemp)
  trap 'rm -f "$state"' EXIT
  jq -n \
    --argjson repo "$repo_json" \
    --argjson va "$(exists "$r/vulnerability-alerts")" \
    --argjson asf "$(get "$r/automated-security-fixes")" \
    --argjson pvr "$(get "$r/private-vulnerability-reporting")" \
    --argjson cs "$(get "$r/code-scanning/default-setup")" \
    --argjson wf "$(get "$r/actions/permissions/workflow")" \
    --argjson ap "$(get "$r/actions/permissions")" \
    --argjson collab "$(get "$r/collaborators?affiliation=all&per_page=100")" --argjson codeowners "$codeowners" \
    --argjson rulesets "$rulesets" --argjson files "$files" '{
      codeowners: $codeowners,
      collaborators: (if $collab == null then null else [$collab[] | {login, push: .permissions.push}] end),
      repo: ($repo | {full_name, visibility, default_branch, allow_merge_commit, delete_branch_on_merge, has_wiki, security_and_analysis}),
      vulnerability_alerts: $va,
      automated_security_fixes: ($asf.enabled // false),
      private_vulnerability_reporting: ($pvr.enabled // false),
      code_scanning_default_setup: ($cs.state // null),
      workflow_permissions: $wf, actions_permissions: $ap,
      rulesets: $rulesets, files: $files }' > "$state"
  lic=$(license_status "$r/license")
  with_license=$(jq --arg lic "$lic" '. + {license_status: $lic}' "$state")
  printf '%s\n' "$with_license" > "$state"
  [[ -n $dump ]] && cp "$state" "$dump"
fi

jq -r '"audit \(.repo.full_name) (\(.repo.visibility))"' "$state"
rows=$(jq -c -f "$here/assets/policy.jq" "$state")
jq -r '.[] | if .why == "" then "\(.v)  \(.c)" else "\(.v)  \(.c): \(.why)" end' <<<"$rows"
denies=$(jq '[.[] | select(.v == "DENY")] | length' <<<"$rows")
unknowns=$(jq '[.[] | select(.v == "UNKNOWN")] | length' <<<"$rows")
if [[ $denies -gt 0 ]]; then echo "FAIL: $denies control(s) denied"; exit 1; fi
if [[ $unknowns -gt 0 ]]; then echo "UNKNOWN: $unknowns control(s) could not be read (not a pass)"; exit 3; fi
echo "PASS"
