---
name: review-baton
description: Independent review of an implementation plan or a branch/PR diff by fresh reviewer sessions that take turns, one at a time; the main session checks every point and decides. Use after writing a plan for a non-trivial change, after finishing an implementation (before the manual test and the PR), or when the user asks ("review the plan", "review the PR"). Never from inside a reviewer session.
argument-hint: "plan [plan-file] | pr [base...head]"
license: MIT
---

# review-baton

Reviewers, each a brand-new session with no history (4th argument of `run-reviewers.sh` in brackets):
- **Claude** (`claude` / `claude-delta` / `claude-recheck`) — Fable; the same questions as Astra. Her first round
  in a run is full `claude` (pr: runs `/pr-review-toolkit:review-pr`); later rounds `claude-delta` (no toolkit).
  `claude` again when the plan/diff gained new files or a new approach (a manual-test fix included). pr only:
  `claude-recheck` = the whole range without the toolkit, for a refused delta (see Full or delta).
- **Sonnet** (`sonnet`) — a different lens: plan = pre-mortem + missed call sites + project contracts;
  pr = break-it scenarios, tests that would not fail without the fix, sibling paths left behind. No toolkit.
- **Sol** (`sol` / `sol-delta`) — Codex's cheap model, same prompts as Astra; a preview of what Astra would find.
  **Plan reviews only.**
- **Astra** (`codex` / `codex-delta`) — the scarcest budget, always last. Her first round in a run is full
  (`codex`); every later one checks only the delta (`codex-delta`, see Context).

Prompts are in `prompts/` — edit them to your taste ( Sol uses `codex-*.txt`, `*-delta.txt` for delta rounds); models and
efforts are at the top of `run-reviewers.sh`. All are read-only. The main session (you) owns every decision.

**Order — one reviewer per round, never two at once.** pr range: `base...head`, default `main...HEAD`.
- **plan:** Claude → Sonnet → Sol → Astra.
- **pr:** Claude → Sonnet → Astra.

A run of this skill = one mode for one task; plan and pr each get their own Sonnet round. Later stages should only
see versions the earlier stages have already cleaned, so they do not spend their budget on the same findings.
A pr review after a manual-test fix continues the same run: same task dir, round numbers go on, the cap is
shared, Sonnet is not repeated, the metrics row is updated in place.

**Claude Code plan mode** blocks the reviewer scripts. Never enter it yourself: write the plan to a file and start
the plan review at once. If the user put you in plan mode, the next step after the plan file (plan mode's own file
will do) is this review, not implementation: call ExitPlanMode only to start it and say so in the request, even if
the user approves "implement". No code edits before the plan review stops.

## One round

1. **Directories:** task dir `<scratchpad>/review-baton/<task-slug>/`, round dir `<task-dir>/round-<N>/`
   (session scratchpad; outside the repo). In round 1 write `<task-dir>/header.md` (see Context) and create
   `<task-dir>/decisions.md` containing only the heading «Decisions from earlier rounds».
2. **Context** — build it with the script, from the repository root (also when rerunning in a reused round dir):
   `bash "$HOME/.claude/skills/review-baton/make-context.sh" plan <round-dir> <reviewer> <plan-file>`
   `bash "$HOME/.claude/skills/review-baton/make-context.sh" pr <round-dir> <reviewer> [base...head]`
   It prints the size of each part. Exit 4 on a `*-delta` reviewer (no earlier round of this reviewer in this task,
   no snapshot, or the delta over 8 KB and over half the plan/diff) → run the full reviewer instead: `codex`, `sol`;
   Claude: plan `claude`, pr `claude-recheck`.
3. **Launch the round's one reviewer in the background** from the repository root, and wait for the completion
   notice (do not poll):
   `bash "$HOME/.claude/skills/review-baton/run-reviewers.sh" <plan|pr> <round-dir> <round-dir>/context.md <claude|claude-delta|claude-recheck|sonnet|sol|sol-delta|codex|codex-delta>`
   Rounds take minutes to tens of minutes. A `FAILED` line, or an empty or missing answer file, is a failed run,
   not a review: read the log and rerun in the same round dir (not a new round), except on a usage limit (see
   below).
   Reviewers may run tests (project allow rules apply to them), so do not build or test yourself while a round
   runs: two builds of one project lock each other's files on Windows.
4. **Guard:** a `GUARD:` line from the script means the working tree changed during the round. Report it to the
   user; do not keep or silently revert the change.
5. **Verify every point yourself, with evidence** — read the cited code, run the command or test, reproduce the
   behaviour. Never adopt a point on the reviewer's authority, never reject one without evidence. Decide each:
   - **ADOPT** — true and worth it; change the plan/code.
   - **REJECT** — false, out of scope, or not worth it; give the evidence.
   - **USER** — needs a product or team decision; collect for the user.
6. **Append the decisions** to the one cumulative `<task-dir>/decisions.md` — `make-context.sh` greps it, so keep
   the format exactly:
   - one heading per round: `## Round <N> — <Reviewer> (<VERDICT>, <min> min) → <FIX|DISPUTE|PASS>`;
   - one line per point: `- <id> <ADOPT|REJECT|USER> <behaviour|cosmetic>: <point> — <reviewer(s)>. Evidence: <file:line / command / fact>`;
     ids run on through the task; `behaviour` if it changes behaviour, design or test logic.
   - One decision per line: split a partly adopted point into two lines. Evidence ≤ ~200 characters.
   - A later reviewer raising a listed point → add it to that line's reviewers, no new line. The user's answer to
     a USER point → change that line to ADOPT/REJECT with «user» as the evidence.
7. **Classify the round and pick the next one** (below), then overwrite the one line of `<task-dir>/state.md`.

## Context

Every reviewer call re-sends the whole context, and Codex makes 10–30 calls per round: each KB costs 10–30×.
Write only what a reviewer who knows nothing needs and cannot get from the plan or diff.

**`header.md`** — written once, by you, ≤ 3 KB (aim 1.5–2.5); edit only when a fact changes. Start from your
investigation notes, verified and cut to this list:
- title: task id + the problem in one line;
- how it was confirmed: tool, role, database, URL, the observed numbers — 1–3 lines;
- root cause with `file:line` — 1–4 lines;
- constraints and the user's decisions taken before the review (scope, out of scope, follow-up tasks);
- where to look: entry files, owning docs (`AGENTS.md` sections, `docs/...`);
- repository path, branch, base commit; **pr:** the intended PR description (title + 3–6 bullets).

Stays out: anything the plan or diff already says (approach, steps, code), review history and round numbers,
decisions (they come from `decisions.md`), side findings not needed to judge the change, transcripts, logs,
pasted code (cite `file:line`). The plan obeys the same rule: no «per round N» notes, no changelog, no rejected
alternatives — those live in `decisions.md`.

**`make-context.sh`** joins `header.md` + the plan/pr part + a decisions excerpt; nothing is retyped. A script
instead of a hand-run `cat`: the excerpt and the diff depend on the reviewer's last round, which the script finds
and you would have to look up and type every round.
- **plan / pr part:** full rounds — the whole plan, or the range with the commit list (pr; the reviewer runs
  `git diff` itself) plus the commits since this reviewer's last round. `*-delta` — the `diff -U3` of the plan
  against the snapshot the reviewer saw (path to the full plan included), or the new commits and their diff limited to
  the PR's files. It snapshots what each reviewer saw (`plan.md`, `head.txt` in the round dir).
- **decisions excerpt**, never the whole ledger: rows before the reviewer's last round shrink to
  «Closed #1–N» + their REJECT/USER lines (so nothing rejected is re-raised); rows since that round go in whole
  — for a delta round these are her own points with the decision on each, then everyone's changes since. A
  reviewer new to the task gets only the first part.
- Targets: decisions excerpt ≤ 5 KB; a `*-delta` context ≤ 15 KB in total. Over that → the header, the plan or
  the decision lines are carrying history: trim them, not the evidence.

## Next round

`state.md` holds one line: `stage=<first stage in the order not passed yet> round=<N> last=<reviewer>:<outcome>`.
Passed stages stay passed. Classify each round by your own decisions, not by its `VERDICT` line (first match):

| Outcome | When | Next round |
|---|---|---|
| **FIX** | adopted ≥1 `behaviour` point | Claude |
| **DISPUTE** | rejected ≥1 `behaviour` point; not Sonnet; the previous round was not this reviewer's DISPUTE | the same reviewer, with the decisions |
| **PASS** | everything else (nothing raised, cosmetic only, USER only, a disputed point repeated) | the reviewer of `stage` |

- A stage passes when its own reviewer's round is PASS. Sonnet's stage passes after its one round, whatever the
  outcome.
- **Stop** when Astra's stage passes. Rejected `behaviour` points Astra still holds go to the report as open
  disagreements.
- A behaviour change from outside a round (the user's answer to a USER point, a manual-test fix) is a FIX. After
  a stop it re-opens Astra's stage only: Claude until PASS, then Astra.
- **Full or delta:** Claude's, Sol's and Astra's first round in a run is full; every later one is `*-delta`. Full
  again only when `make-context.sh` refuses the delta (exit 4), or the approach changed or files were added since
  that reviewer's last round (then say why in the report). Claude's full pr round after a refusal alone is
  `claude-recheck`; after a new approach or new files, `claude`.
- The `VERDICT` line feeds only the report and `astra-first` (missing or malformed = `CHANGES`).
- **Usage limit** in a Sol/Astra log: the attempt is not a round; reuse its round dir later. Sol → its stage passes
  unrun. Astra → run every round that does not need Astra, tell the user the reset time from the log, and schedule
  her round with a one-shot `CronCreate` a few minutes after the reset (prompt: task dir, round dir, "run Astra's
  round"); it fires only while this session is open and idle. Meanwhile, in pr mode, manual-test may run; its fixes are FIXes here. No PR is opened until Astra's
  stage passes.
- **Cap:** 100 rounds per run, continuations included — a safety net, not a target. Then you decide alone and list
  the open disagreements.

## Codex sessions

Every Codex round is a new `codex exec` session; resuming is deliberately not used (checked on codex-cli 0.169.0):
- `codex exec resume <id>` works non-interactively but re-sends her whole previous session — 60–100k tokens,
  likely uncached after the time between rounds — on every call: ~3× a new delta session.
- `codex exec` has no compact command or flag; forced compaction exists only in the experimental app-server
  (`thread/compact/start`). It costs one call over the full history, and Codex compaction keeps the user
  messages (her full-round prompt): estimated ~2× a new delta session.
- Fixed overhead per call is ~23k tokens whatever we send; `--disable plugins` cuts ~5k of it.
- Claude reviewers: every round is a new `claude -p` session, no `--resume`. A resumed session re-reads its whole
  history (a toolkit round with sub-agents is large; the prompt cache expires between rounds), and her own old
  conclusions anchor the recheck; `claude-delta` gives the continuity through the diff + decisions excerpt.
- The `done` line shows the context KB and, for Codex, total/cached tokens, the 5-hour limit reached and the
  session id (from `~/.codex/sessions/**/rollout-*-<id>.jsonl`; the log's «tokens used» is uncached only).

## Metrics

Trial of the Sonnet and Sol stages, and a check whether review loops run long; no baseline, judge only from rows
recorded with this order. Ledger: `$HOME/.claude/skills/review-baton/metrics.md` (persistent; the scratchpad is
not). Before the report, append one row per run with `>>` (a continued run edits its row instead), counted from
`decisions.md` and the script's `done in …` lines, and repeat it in the report:
- **task** — task id and PR id when known, e.g. `TASK-42 !17`;
- **total** — rounds in the run;
- **rounds** — per reviewer, e.g. `C3 S1 L2 A1` (Claude, Sonnet, Sol, Astra);
- **min** — per reviewer, total minutes, e.g. `C41 S18 L9 A12`;
- **adopted** — per reviewer, adopted `behaviour` points it raised first;
- **astra-first** — Astra's first verdict (`AGREE` / `CHANGES`);
- **astra ctx/tok** — per Astra round: context KB / tokens used, `d` = delta round, e.g. `38/1.1M 9d/0.2M`;
- **notes** — continuations (`+manual-test ×N`), usage-limit waits, the cap if hit, Claude ctx KB full/delta
  (e.g. `C ctx 25, 4–8d`).

After 5 rows per mode, report to the user (five runs give a signal, not proof):
- **Sonnet** — adopted below 1 per run on average, or its minutes per adopted point above an Astra round →
  candidate for removal.
- **Sol** — pays off when its `adopted` is regularly above 0 and `astra-first` is mostly `AGREE`; if Sol rarely
  adopts anything while Astra keeps finding behaviour points, Sol is not a preview of Astra.
- **Loops** — median and max `total` per mode, and whether a lower cap is worth setting.
- **Astra cost** — tokens per full and per delta round; whether a later full round or the manual test found
  something a delta round let through. The same check for Claude's delta rounds (Sonnet, Astra or the manual test
  as the later finder).

## Report to the user

Concise, per round: what each reviewer raised, what was adopted / rejected (with the evidence) / left for the
user, the final verdicts and the metrics row. Then the final plan, or the state of the diff. USER points go to
**Open Qs**. After a pr run, the next step is your manual test, then the PR.
