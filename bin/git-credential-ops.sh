#!/bin/bash
# git-credential-ops.sh get: gives git the token of the organization a repository belongs to, from
# the same variables as gh_as. Set up as the credential helper of github.com in a worker run. No
# checkout holds a token of its own, so a push takes the new ones after they were made again.
# git asks with "key=value" lines on stdin; the path comes with credential.useHttpPath.
set -uo pipefail
[ "${1:-}" = get ] || exit 0
path=""
while IFS= read -r line && [ -n "$line" ]; do
  case "$line" in path=*) path=${line#path=} ;; esac
done
# Any other owner is public for us, so git asks without a token there
case "$path" in vanillabp/* | vanillabp-blueprints/* | Phactum/*) ;; *) exit 0 ;; esac
[ -n "${GH_TOKEN_VANILLABP:-}" ] || exit 0
. "$(dirname "$0")/lib.sh"
token=$(token_for "$path") && [ -n "$token" ] || exit 0
printf 'username=x-access-token\npassword=%s\n' "$token"
