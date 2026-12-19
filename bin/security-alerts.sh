#!/bin/bash
# Task S of OPERATIONS.md: prints the open security alerts of every repository of repos.txt,
# one JSON object per line. Used by the weekly report (counts only) and by find-work.sh (the
# Dependabot alerts a worker takes).
#
#   {"repository", "kind": "dependabot", "number", "severity", "url", "package", "scope",
#    "relationship", "manifest", "patched", "createdAt"}
#   {"repository", "kind": "code-scanning", "number", "severity", "url", "createdAt"}
#   {"repository", "kind": "secret-scanning", "number", "url", "createdAt"}
#   {"repository", "kind": <one of the three>, "unreadable": <gh's error>}
#
# A list GitHub refuses comes out as "unreadable": the feature is off in that repository, or
# the app lacks the permission to read it. That is a finding of its own, not "no alerts".
#
# Usage: security-alerts.sh [dependabot|code-scanning|secret-scanning ...], all three if none
# is given.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

kinds=("$@")
[ ${#kinds[@]} -gt 0 ] || kinds=(dependabot code-scanning secret-scanning)

error=$(mktemp)
list=$(mktemp)
trap 'rm -f "$error" "$list"' EXIT

# read_list <repo> <kind> <api path> <jq filter>: the alerts, or one line which says that the
# list could not be read, and why. gh prints the body of a refused call on stdout, so the
# output is kept back until the call succeeded.
read_list() {
  if gh_as "$1" api --paginate "$3" --jq "$4" > "$list" 2> "$error"; then
    cat "$list"
  else
    jq -n -c --arg repository "$1" --arg kind "$2" --rawfile error "$error" \
      '{repository: $repository, kind: $kind, unreadable: ($error | rtrimstr("\n") | gsub("\n"; " "))}'
  fi
}

for repo in $(repos); do
  for kind in "${kinds[@]}"; do
    case "$kind" in
      dependabot)
        read_list "$repo" "$kind" "repos/$repo/dependabot/alerts?state=open&per_page=100" \
          ".[] | {repository: \"$repo\", kind: \"dependabot\", number, url: .html_url,
                      severity: .security_advisory.severity,
                      package: .dependency.package.name, scope: .dependency.scope,
                      relationship: .dependency.relationship, manifest: .dependency.manifest_path,
                      patched: .security_vulnerability.first_patched_version.identifier,
                      createdAt: .created_at}"
        ;;
      code-scanning)
        read_list "$repo" "$kind" "repos/$repo/code-scanning/alerts?state=open&per_page=100" \
          ".[] | {repository: \"$repo\", kind: \"code-scanning\", number, url: .html_url,
                      severity: (.rule.security_severity_level // .rule.severity),
                      createdAt: .created_at}"
        ;;
      secret-scanning)
        read_list "$repo" "$kind" "repos/$repo/secret-scanning/alerts?state=open&per_page=100" \
          ".[] | {repository: \"$repo\", kind: \"secret-scanning\", number, url: .html_url,
                      createdAt: .created_at}"
        ;;
      *)
        echo "unknown kind of alert: $kind" >&2
        exit 2
        ;;
    esac
  done
done
