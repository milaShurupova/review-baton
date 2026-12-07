#!/usr/bin/env bash
# Fresh, independent, read-only review sessions.
# Usage (from the repository root):
#   run-reviewers.sh <plan|pr> <round-dir> <context-file> <claude|claude-delta|claude-recheck|sonnet|sol|sol-delta|codex|codex-delta>
# Writes <round-dir>/<reviewer>.md (final answer), <reviewer>.prompt.md (what was sent) and <reviewer>.log;
# *-delta writes under the plain name (codex-delta -> codex.md, claude-delta -> claude.md). Build <context-file> with make-context.sh.
set -u
# A reviewer session must never start reviewers of its own.
[ -z "${REVIEW_BATON_CHILD:-}" ] || { echo "nested review-baton refused" >&2; exit 3; }
export REVIEW_BATON_CHILD=1

# Reviewer settings: change the models and efforts to the ones you have.
CODEX_MODEL="gpt-6.2-astra"
CODEX_EFFORT="high"
CLAUDE_MODEL="claude-fable-5-2"
CLAUDE_EFFORT="high"
SONNET_MODEL="claude-sonnet-5-5"
SONNET_EFFORT="max"
SOL_MODEL="gpt-6.2-sol"
SOL_EFFORT="high"
TIMEOUT_S=5400

# Claude reviewer runs in dontAsk mode: only these tools; everything else is denied.
CLAUDE_TOOLS=(
  Read Grep Glob Agent Skill TodoWrite
  "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" "Bash(git status:*)"
  "Bash(git merge-base:*)" "Bash(git rev-parse:*)" "Bash(git ls-files:*)" "Bash(git blame:*)" "Bash(git grep:*)"
  "Bash(ls:*)" "Bash(cat:*)" "Bash(head:*)" "Bash(tail:*)" "Bash(wc:*)" "Bash(grep:*)" "Bash(rg:*)"
  "Bash(cd:*)" "Bash(pwd)" "Bash(sort:*)" "Bash(uniq:*)"
  "PowerShell(git diff:*)" "PowerShell(git log:*)" "PowerShell(git show:*)" "PowerShell(git status:*)"
  "PowerShell(Get-Content:*)" "PowerShell(Select-String:*)" "PowerShell(Get-ChildItem:*)"
)

# Project allow rules (e.g. .claude/settings.local.json) also apply to the reviewer and its sub-agents; deny rules win
# over them. Tests may run; edits, git state changes, servers and process kills may not.
CLAUDE_DENY=(
  Edit Write NotebookEdit
  "Bash(git stash *)" "Bash(git push *)" "Bash(git commit *)" "Bash(git checkout *)" "Bash(git switch *)"
  "Bash(git reset *)" "Bash(git restore *)" "Bash(git clean *)" "Bash(git rebase *)" "Bash(git merge *)"
  "Bash(git branch *)" "Bash(git tag *)" "Bash(git add *)" "Bash(rm *)" "Bash(mv *)"
  "Bash(dotnet run *)" "Bash(npm start *)" "Bash(yarn dev *)" "Bash(yarn install *)" "Bash(python *)" "Bash(awk *)"
  "PowerShell(Stop-Process *)" "PowerShell(Remove-Item *)" "PowerShell(Set-Content *)" "PowerShell(Out-File *)"
  "PowerShell(dotnet run *)" "PowerShell(git stash *)" "PowerShell(git checkout *)" "PowerShell(git reset *)"
)

mode="${1:-}"; dir="${2:-}"; ctx="${3:-}"; who="${4:-}"
usage="usage: run-reviewers.sh <plan|pr> <round-dir> <context-file> <claude|claude-delta|claude-recheck|sonnet|sol|sol-delta|codex|codex-delta>"
case "$mode" in plan|pr) ;; *) echo "$usage" >&2; exit 2 ;; esac
case "$who" in claude|claude-delta|claude-recheck|sonnet|sol|sol-delta|codex|codex-delta) ;; *) echo "$usage" >&2; exit 2 ;; esac
[ "$mode$who" != planclaude-recheck ] || { echo "plan review uses claude, not claude-recheck" >&2; exit 2; }
[ -f "$ctx" ] || { echo "no context file: $ctx" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$dir"
before="$(git status --porcelain 2>/dev/null)"

compose() { cat "$1"; printf '\n'; cat "$here/prompts/footer.txt"; printf '\n'; cat "$ctx"; }

pids=()
# run_codex <name> <model> <effort> <prompt-file>
# Always a new session: a resumed one re-sends its whole old history on every call (SKILL.md → Codex sessions).
# --disable plugins: ~20 KB of plugin tools and skill lists less on every call; a reviewer needs none of them.
run_codex() {
  compose "$4" > "$dir/$1.prompt.md"
  timeout "$TIMEOUT_S" codex exec -m "$2" -c "model_reasoning_effort=$3" -s read-only --disable plugins \
    -o "$dir/$1.md" - < "$dir/$1.prompt.md" > "$dir/$1.log" 2>&1 &
  pids+=("$1:$!")
}
# run_claude <name> <model> <effort> <prompt-file>
run_claude() {
  compose "$4" > "$dir/$1.prompt.md"
  timeout "$TIMEOUT_S" claude -p --model "$2" --effort "$3" \
    --permission-mode dontAsk --allowedTools "${CLAUDE_TOOLS[@]}" --disallowedTools "${CLAUDE_DENY[@]}" \
    --output-format text \
    < "$dir/$1.prompt.md" > "$dir/$1.md" 2> "$dir/$1.log" &
  pids+=("$1:$!")
}

case "$who" in
  claude) run_claude claude "$CLAUDE_MODEL" "$CLAUDE_EFFORT" "$here/prompts/claude-$mode.txt" ;;
  sonnet) run_claude sonnet "$SONNET_MODEL" "$SONNET_EFFORT" "$here/prompts/sonnet-$mode.txt" ;;
  sol)    run_codex  sol    "$SOL_MODEL"    "$SOL_EFFORT"    "$here/prompts/codex-$mode.txt" ;;
  claude-delta)
          run_claude claude "$CLAUDE_MODEL" "$CLAUDE_EFFORT" "$here/prompts/claude-$mode-delta.txt" ;;
  claude-recheck)
          run_claude claude "$CLAUDE_MODEL" "$CLAUDE_EFFORT" "$here/prompts/claude-$mode-recheck.txt" ;;
  codex)  run_codex  codex  "$CODEX_MODEL"  "$CODEX_EFFORT"  "$here/prompts/codex-$mode.txt" ;;
  sol-delta)
          run_codex  sol    "$SOL_MODEL"    "$SOL_EFFORT"    "$here/prompts/codex-$mode-delta.txt" ;;
  codex-delta)
          run_codex  codex  "$CODEX_MODEL"  "$CODEX_EFFORT"  "$here/prompts/codex-$mode-delta.txt" ;;
esac

# codex_usage <log>: session id from the log; total/cached tokens and the 5-hour limit from its rollout file.
# The log's own "tokens used" counts only uncached input + output; it is the fallback.
codex_usage() {
  local sid roll u
  sid="$(sed -n 's/^session id: //p' "$1" | head -1)"
  roll="$(ls "${CODEX_HOME:-$HOME/.codex}"/sessions/*/*/*/rollout-*"${sid:-none}".jsonl 2>/dev/null | head -1)"
  u="$( [ -n "$roll" ] && grep -o '"total_token_usage":{[^}]*}' "$roll" | tail -1 \
    | sed -n 's/.*"cached_input_tokens":\([0-9]*\).*"total_tokens":\([0-9]*\).*/\2 \1/p')"
  if [ -n "$u" ]; then
    set -- $u
    printf 'tokens %sk (cached %sk), 5h limit at %s%%, session %s' "$(( $1 / 1000 ))" "$(( $2 / 1000 ))" \
      "$(grep -o '"primary":{"used_percent":[0-9.]*' "$roll" | tail -1 | sed 's/.*://')" "$sid"
  else
    printf 'uncached tokens %s, session %s' "$(sed -n '/^tokens used$/{n;p;}' "$1" | tail -1)" "${sid:-?}"
  fi
}

status=0
for entry in "${pids[@]}"; do
  name="${entry%%:*}"; pid="${entry#*:}"
  wait "$pid"; rc=$?
  # For the metrics: context size, and for Codex the tokens and limit used.
  extra="context $(( ($(wc -c < "$ctx") + 1023) / 1024 )) KB"
  case "$name" in sol|codex) extra="$extra, $(codex_usage "$dir/$name.log")" ;; esac
  if [ "$rc" -eq 0 ]; then
    echo "$name: done in $(( (SECONDS + 59) / 60 )) min, $extra -> $dir/$name.md"
  else
    echo "$name: FAILED (exit $rc), $extra -> see $dir/$name.log"; status=1
  fi
done
[ "$before" = "$(git status --porcelain 2>/dev/null)" ] || { echo "GUARD: working tree changed during the round"; status=1; }
exit $status
