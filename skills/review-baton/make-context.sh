#!/usr/bin/env bash
# Builds <round-dir>/context.md for one round from the hand-written header.md and decisions.md.
# Usage (from the repository root):
#   make-context.sh plan <round-dir> <reviewer> <plan-file>
#   make-context.sh pr   <round-dir> <reviewer> [<base...head>]     (default main...HEAD)
# <reviewer> as for run-reviewers.sh. <round-dir> is <task-dir>/round-<N>.
# Also snapshots what the reviewer saw (plan.md / head.txt) so a later delta round can diff against it.
# Exit 4: a *-delta reviewer cannot get a delta here; run the full reviewer.
set -u
mode="${1:-}"; dir="${2:-}"; who="${3:-}"; src="${4:-}"
usage="usage: make-context.sh <plan|pr> <round-dir> <claude|claude-delta|claude-recheck|sonnet|sol|sol-delta|codex|codex-delta> [<plan-file>|<base...head>]"
case "$mode" in plan|pr) ;; *) echo "$usage" >&2; exit 2 ;; esac
case "$who" in
  claude|claude-delta|claude-recheck) name=claude ;; sonnet) name=sonnet ;;
  sol|sol-delta) name=sol ;; codex|codex-delta) name=codex ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
case "$who" in *-delta) delta=1 ;; *) delta= ;; esac
mkdir -p "$dir"
dir="$(cd "$dir" && pwd)"; task="$(dirname "$dir")"; N="${dir##*round-}"
[ "$N" -eq "$N" ] 2>/dev/null || { echo "round dir must be <task-dir>/round-<N>: $dir" >&2; exit 2; }
[ -f "$task/header.md" ] && [ -f "$task/decisions.md" ] || { echo "need $task/header.md and decisions.md" >&2; exit 2; }

# The reviewer's last real round in this task: its answer has a VERDICT line (usage-limit attempts have none).
last=""
for d in "$task"/round-*; do
  n="${d##*round-}"; [ "$n" -lt "$N" ] 2>/dev/null || continue
  grep -qE 'VERDICT: *(AGREE|CHANGES)' "$d/$name.md" 2>/dev/null || continue
  { [ -z "$last" ] || [ "$n" -gt "$last" ]; } && last="$n"
done
[ -z "$delta" ] || [ -n "$last" ] || { echo "$who: no earlier $name round in $task; run the full reviewer" >&2; exit 4; }
refuse() { echo "$1: run the full reviewer" >&2; exit 4; }
# A delta over 8 KB that is also over half the whole is no longer a delta.
too_big() { [ "$1" -gt 8192 ] && [ $(( $1 * 2 )) -gt "$2" ]; }

part="$dir/.part"
# --- plan or pr part ------------------------------------------------------------------------------
if [ "$mode" = plan ]; then
  [ -f "$src" ] || { echo "plan review needs the plan file" >&2; exit 2; }
  cp "$src" "$dir/plan.md"
  if [ -z "$delta" ]; then
    cp "$src" "$part"
  else
    prev="$task/round-$last/plan.md"
    [ -f "$prev" ] || refuse "no plan snapshot in round-$last"
    abs="$(cd "$(dirname "$src")" && pwd)/$(basename "$src")"; abs="$(cygpath -m "$abs" 2>/dev/null || echo "$abs")"
    where="The whole current plan: $abs — read only the parts you need."
    if cmp -s "$prev" "$src"; then
      printf '## The plan has not changed since your round %s: check the decisions below.\n%s\n' "$last" "$where" > "$part"
    else
      { echo "## What changed in the plan since your round $last"; echo "$where"; echo '```diff'
        diff -U3 --strip-trailing-cr --label "plan, round $last" --label "plan now" "$prev" "$src"
        echo '```'; } > "$part"
    fi
    size=$(wc -c < "$part"); whole=$(wc -c < "$src")
    ! too_big "$size" "$whole" || refuse "delta $size B > 8 KB and half the plan $whole B"
  fi
else
  range="${src:-main...HEAD}"; base="${range%%...*}"; head="${range##*...}"
  sha="$(git rev-parse --verify "$head^{commit}")" || exit 2
  echo "$sha" > "$dir/head.txt"
  prevsha=""; [ -n "$last" ] && [ -f "$task/round-$last/head.txt" ] && prevsha="$(cat "$task/round-$last/head.txt")"
  if [ -z "$delta" ]; then
    { echo "## PR: \`git diff $base...$sha\`"
      git log --oneline "$base..$sha"
      if [ -n "$prevsha" ] && [ "$prevsha" != "$sha" ]; then
        echo "Added since your round $last:"; git log --oneline --first-parent "$prevsha..$sha"
      fi; } > "$part"
  else
    [ -n "$prevsha" ] || refuse "no head.txt in round-$last"
    if [ "$prevsha" = "$sha" ]; then
      echo "## The PR has not changed since your round $last (\`git diff $base...$sha\`): check the decisions below." > "$part"
    else
      # Limited to the PR's files, so a merge of main in between does not flood the delta.
      mapfile -t files < <(git diff --name-only "$base...$sha")
      { echo "## What changed in the PR since your round $last"
        echo "Whole diff: \`git diff $base...$sha\`. Below: the commits since your round and \`git diff $prevsha $sha -- <PR files>\`:"
        git log --oneline --first-parent "$prevsha..$sha"
        echo '```diff'; git diff "$prevsha" "$sha" -- "${files[@]}"; echo '```'; } > "$part"
    fi
    size=$(wc -c < "$part"); whole=$(git diff "$base...$sha" | wc -c)
    ! too_big "$size" "$whole" || refuse "delta $size B > 8 KB and half the PR diff $whole B"
  fi
fi

# --- decisions excerpt ----------------------------------------------------------------------------
# Never the whole ledger: rows before the reviewer's last round shrink to "closed #1–N" + their REJECT/USER
# lines; rows since that round go in whole. A reviewer new to the task gets only the first part.
dec="$task/decisions.md"
if [ -n "$last" ]; then
  before=$(sed -n "/^## Round $last /q;p" "$dec"); since=$(sed -n "/^## Round $last /,\$p" "$dec")
else
  before=$(cat "$dec"); since=""
fi
maxid=$(printf '%s\n' "$before" | sed -n 's/^- \([0-9][0-9]*\) .*/\1/p' | sort -n | tail -1)
{ echo "# Decisions from earlier rounds"
  if [ -n "$maxid" ]; then
    echo "Closed #1–$maxid; the adopted ones are already in the plan/diff. Rejected, and waiting for the user (do not raise them again without new evidence):"
    printf '%s\n' "$before" | grep -E '^- [0-9]+ (REJECT|USER)' || echo "- none"
  fi
  [ -z "$since" ] || { echo; printf '%s\n' "$since"; }
  [ -n "$maxid$since" ] || echo "None yet."; } > "$dir/.dec"

{ cat "$task/header.md"; echo; cat "$part"; echo; cat "$dir/.dec"; } > "$dir/context.md"
label="$mode"; [ -z "$delta" ] || label=delta
printf 'context.md: header %s B + %s %s B + decisions %s B = %s B%s\n' \
  "$(wc -c < "$task/header.md")" "$label" "$(wc -c < "$part")" "$(wc -c < "$dir/.dec")" \
  "$(wc -c < "$dir/context.md")" "${last:+ (last $name round: $last)}"
[ "$(wc -c < "$task/header.md")" -le 3072 ] || echo "WARN: header.md over 3 KB — trim it (SKILL.md → Context)"
rm -f "$part" "$dir/.dec"
