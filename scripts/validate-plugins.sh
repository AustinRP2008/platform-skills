#!/usr/bin/env bash
# Offline structure check of the plugin marketplace. No network.
# Usage: scripts/validate-plugins.sh [ROOT]      (ROOT defaults to the repository root)
# Checks, for ROOT/.claude-plugin/marketplace.json:
#   - every entry points at an existing plugin directory
#   - each plugin has .claude-plugin/plugin.json whose name equals the marketplace entry name
#   - version lives in the plugin manifest or nowhere: a marketplace entry never carries one
#   - every skill directory has SKILL.md with name and description frontmatter, and name equals the directory
# If the claude CLI is on PATH it also runs `claude plugin validate --strict ROOT`; without the CLI that one
# step prints SKIPPED and the rest still decides the exit code.
# Exit 0 clean, 1 findings, 3 a manifest could not be parsed (takes priority over 1).
set -euo pipefail
shopt -s nullglob
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
market=$root/.claude-plugin/marketplace.json
findings=0 parse_errors=0
finding() { echo "FINDING $*"; findings=$((findings+1)); }
unparsable() { echo "UNPARSABLE $*"; parse_errors=$((parse_errors+1)); }

[[ -f $market ]] || { echo "UNPARSABLE no marketplace manifest at $market"; exit 3; }
if ! jq -e 'type == "object" and (.plugins | type == "array")' "$market" >/dev/null 2>&1; then
  echo "UNPARSABLE $market is not valid JSON with a plugins array"; exit 3
fi

# skill_field FILE KEY: the top-level frontmatter value of KEY. Folded or literal blocks (> or |) count as set
# when an indented line follows. Prints nothing when the key is absent or empty.
skill_field() {
  awk -v key="$2" 'BEGIN { q = sprintf("%c", 39) }
    NR == 1 { if ($0 != "---") exit; next }
    /^---[[:space:]]*$/ { exit }
    $0 ~ "^" key ":" {
      v = $0; sub("^" key ":[[:space:]]*", "", v)
      sub(/^"/, "", v); sub(/"$/, "", v); sub("^" q, "", v); sub(q "$", "", v)
      if (v ~ /^[>|][+-]?$/) { block = 1; next }
      print v; exit
    }
    block && /^[[:space:]]+[^[:space:]]/ { print "(block)"; exit }
    block && /^[^[:space:]]/ { exit }
  ' "$1"
}

count=$(jq '.plugins | length' "$market")
for ((i = 0; i < count; i++)); do
  name=$(jq -r ".plugins[$i].name // empty" "$market")
  source=$(jq -r ".plugins[$i].source | if type == \"string\" then . else \"\" end" "$market")
  if [[ -z $name ]]; then finding "marketplace entry $i has no name"; continue; fi
  if jq -e ".plugins[$i] | has(\"version\")" "$market" >/dev/null; then
    finding "marketplace entry $name carries a version; keep version in the plugin manifest only"
  fi
  if [[ -z $source ]]; then echo "note  $name: non-local source, structure checks skipped"; continue; fi
  dir=$root/${source#./}
  if [[ ! -d $dir ]]; then finding "marketplace entry $name: source $source is not a directory"; continue; fi
  manifest=$dir/.claude-plugin/plugin.json
  if [[ ! -f $manifest ]]; then
    finding "$name: no $source/.claude-plugin/plugin.json"
  elif ! jq -e 'type == "object"' "$manifest" >/dev/null 2>&1; then
    unparsable "$manifest is not a valid JSON object"
  else
    mname=$(jq -r '.name // empty' "$manifest")
    [[ $mname == "$name" ]] || finding "$name: plugin.json name is '$mname', marketplace entry says '$name'"
  fi
  for skill in "$dir"/skills/*/; do
    sdir=$(basename "$skill")
    smd=${skill}SKILL.md
    if [[ ! -f $smd ]]; then finding "$name/$sdir: no SKILL.md"; continue; fi
    if [[ $(head -n 1 "$smd") != "---" ]]; then finding "$name/$sdir: SKILL.md has no frontmatter"; continue; fi
    sname=$(skill_field "$smd" name)
    sdesc=$(skill_field "$smd" description)
    [[ -n $sname ]] || finding "$name/$sdir: SKILL.md frontmatter has no name"
    [[ -n $sdesc ]] || finding "$name/$sdir: SKILL.md frontmatter has no description"
    if [[ -n $sname && $sname != "$sdir" ]]; then finding "$name/$sdir: skill name '$sname' must equal its directory '$sdir'"; fi
  done
done

if command -v claude >/dev/null 2>&1; then
  if claude plugin validate --strict "$root" >/dev/null 2>&1 </dev/null; then
    echo "ok    claude plugin validate --strict"
  else
    finding "claude plugin validate --strict failed (run it for the report)"
  fi
else
  echo "SKIPPED claude plugin validate --strict: claude CLI not on PATH"
fi

if [[ $parse_errors -gt 0 ]]; then echo "exit 3: $parse_errors manifest(s) could not be parsed"; exit 3; fi
if [[ $findings -gt 0 ]]; then echo "exit 1: $findings finding(s)"; exit 1; fi
echo "PASS: $count plugins"
