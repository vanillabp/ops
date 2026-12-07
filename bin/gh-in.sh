#!/bin/bash
# gh-in.sh <owner/repo> <gh arguments>: runs gh with the token of the repository's
# organization, for a repository a worker checked out with bin/check-out.sh.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
repo=${1:?owner/repo}
shift
gh_as "$repo" "$@"
