#!/bin/bash
# One round of a worker: runs Claude on the target with the tokens of this round.
#
# A token of the app lives one hour, and Claude must not have the key which makes new ones. So
# a worker whose tokens get old ends its turn with "STATUS: new-tokens" (wait-idle.sh tells it
# to). This script then says again=true, the workflow makes new tokens, and the next
# round (ROUND > 1) continues the same Claude session on the same machine, with all checkouts and
# builds in place. After the last round the status stays in result.md, and
# record-worker-result.sh hands the target to a later worker.
set -uo pipefail
mkdir -p "$OUT_DIR"
result="$OUT_DIR/result.md"

resume=()
if [ "${ROUND:-1}" -gt 1 ]; then
  # Claude Code keeps the sessions of a project under a key made from its path
  session=$(ls -t "$HOME/.claude/projects/$(sed 's|[/.]|-|g' <<< "$PWD")"/*.jsonl 2>/dev/null | head -n 1)
  if [ -z "$session" ]; then
    echo "::error::No session to continue."
    exit 1
  fi
  resume=(--resume "$(basename "$session" .jsonl)")
  prompt=$(cat "$OPS_DIR/prompts/new-tokens.md")
else
  export NUMBER=${TARGET%@*} ANSWER_URL=$ISSUE_URL RUN_URL=$ISSUE_URL
  prompt=$(envsubst '$REPOSITORY $TARGET $NUMBER $ISSUE_URL $RUN_URL $ANSWER_URL $OPS_DIR $REPO_DIR $OUT_DIR' \
    < "$OPS_DIR/prompts/worker-$KIND.md")
  prompt="$prompt

$(cat "$OPS_DIR/prompts/other-repositories.md")

$(cat "$OPS_DIR/prompts/worker-result.md")"
  if [ -n "${RESUME:-}" ]; then
    resume=(--resume "$RESUME")
    prompt="$(cat "$OPS_DIR/prompts/resumed.md")

$prompt"
  fi
fi

"$OPS_DIR/bin/run-claude.sh" "$RUNNER_TEMP/claude-limit" -p "$prompt" "${resume[@]}" \
  --model opus \
  --max-turns 250 \
  --permission-mode acceptEdits \
  --allowedTools "Bash,Read,Write,Edit,Glob,Grep,WebFetch" \
  --add-dir "$OPS_DIR" "$OUT_DIR"
code=$?

if [ "$code" -eq 0 ] && [ -z "${LAST_ROUND:-}" ] && [ "$(head -n 1 "$result" 2>/dev/null)" = "STATUS: new-tokens" ]; then
  # a later round which breaks off must not leave this status behind
  rm -f "$result"
  echo "again=true" >> "$GITHUB_OUTPUT"
  echo "The tokens are old. The next round continues with new ones."
fi
exit "$code"
