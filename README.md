# review-baton

AI reviewers take turns to check your plan or your code.
Each reviewer starts in a fresh session and can only read.
Your main Claude Code session checks every point and decides.

**Website with pictures:** https://milashurupova.github.io/review-baton/

It is a skill for [Claude Code](https://claude.com/claude-code).

## Install

```sh
gh skill install milaShurupova/review-baton review-baton --agent claude-code --scope user
```

This needs [GitHub CLI](https://cli.github.com/) 2.90 or newer.

No GitHub CLI? Download [the ZIP](https://github.com/milaShurupova/review-baton/archive/refs/heads/main.zip)
and copy the folder `skills/review-baton` to `~/.claude/skills/`.
You should get the file `~/.claude/skills/review-baton/SKILL.md`.

## What you need

- **Claude Code.** Log in once.
- **Codex CLI**, logged in (`npm install -g @openai/codex`, then `codex login`). Two reviewers (Sol and Astra) use it.
  No Codex? See [Change the reviewers](#change-the-reviewers).
- **The pr-review-toolkit plugin**, for code review only. In Claude Code type:
  `/plugin install pr-review-toolkit@claude-plugins-official`
- **bash 4 or newer, git, diff, timeout.**
  - Windows: use Git Bash.
  - macOS: `brew install bash coreutils`, and put the coreutils `gnubin` folder in your `PATH`
    (without it the command is called `gtimeout`).
- **Tests.** Reviewers run tests only if the project settings allow the test commands
  (for example in `.claude/settings.local.json`).

## Use it

Open Claude Code in the root of your repository and type:

```text
/review-baton plan path/to/plan.md
/review-baton pr main...HEAD
```

Or just ask: "review the plan" or "review the PR".

- `main` is your base branch. Code review looks at commits only: changes that are not committed are not reviewed.
- One round takes from a few minutes to tens of minutes. It runs in the background.
- At the end you get a report in the chat: what was adopted, what was rejected and why, and questions for you.
- After a code review, the report says the next step is "your manual test, then the PR". "Your manual test" means whatever final check you do: by hand or with your own test agent. The skill does not run it.

## Six words

| Word | Meaning |
|---|---|
| **Author** | Your normal Claude Code session. It writes the plan or the code and decides what to do with each point. The skill calls it "the main session". |
| **Reviewer** | A separate agent that starts from zero. It can only read. It writes points and ends with a verdict: `AGREE` or `CHANGES`. |
| **Round** | One reviewer read and answered, and the author handled every point. |
| **Ledger** | The file where the author writes the decision on each point (`decisions.md`). It is the only memory between rounds. |
| **Run** | The whole review of one plan or one diff: all rounds, from the first Claude round to a PASS from Astra. |
| **Delta** | Only what changed since this reviewer's last round. Later rounds look at the delta, not at everything again. |

## One round

There is always only one reviewer at a time. The next reviewer must see the version that is already fixed.

```mermaid
flowchart LR
  A["Author builds the context<br/>(task header + plan or commits + part of the ledger)"] --> R["Reviewer<br/>fresh session, read only"]
  R -->|"points with code links + verdict"| C["Author checks each point<br/>in the code or with a test"]
  C -->|"one decision per point"| L["Ledger<br/>adopt / reject / ask the user"]
  L --> N["Next round"]
```

The author never trusts a point just because a reviewer said it. For each point the author:

- **adopts** it: the point is true, so the plan or the code changes;
- **rejects** it: the point is wrong or not worth it, and the author writes the proof;
- **asks the user**: it is a product question, not a code question.

Each decision also gets a mark: `behaviour` (changes logic, design or tests) or `cosmetic` (wording, a name, a comment).

## Who goes next

The order is fixed. Cheap reviewers go first and clean up the easy problems.
The most expensive reviewer goes last and spends its budget only on what everyone else missed.

- **plan:** Claude → Sonnet → Sol → Astra
- **pr:** Claude → Sonnet → Astra

```mermaid
flowchart TD
  Q1{"Did the author adopt<br/>a behaviour change?"} -->|yes| FIX["FIX → Claude checks the fix,<br/>then back to the first stage without a PASS"]
  Q1 -->|no| Q2{"Did the author reject<br/>a behaviour point?<br/>(not Sonnet, not a second dispute in a row)"}
  Q2 -->|yes| DISPUTE["DISPUTE → the same reviewer again,<br/>now with the proof"]
  Q2 -->|no| PASS["PASS → next stage.<br/>After Astra: stop"]
```

- The author decides by its own decisions, not by the reviewer's verdict.
- A stage that passed does not run again. Example: Astra finds a bug → FIX → Claude checks the fix → PASS → straight back to Astra.
- If Astra still disagrees after a dispute, her points go to the report as open disagreements.

## The reviewers

| Reviewer | Model (default) | What it looks for |
|---|---|---|
| **Claude** | `claude-fable-5-2` | Does the fix solve the problem? Regressions? Too complex? Can it be simpler? For a PR it also runs `pr-review-toolkit`. |
| **Sonnet** | `claude-sonnet-5-5` | A different view. Plan: a pre-mortem ("it broke in two weeks — why?") and missed places. PR: tries to break it, and checks that the tests would fail without the fix. Runs once per run. |
| **Sol** | `gpt-6.2-sol` (Codex) | Cheap preview of Astra. Same questions as Astra. Plan only. |
| **Astra** | `gpt-6.2-astra` (Codex) | The strongest and most expensive. Always last. |

## Safety

- Reviewers can only read. Edits, commits, `git checkout`, deleting files and starting servers are blocked.
- A reviewer cannot start other reviewers.
- If the working tree changes during a round, the script prints a `GUARD:` line, and the author tells you.

## Change the reviewers

Everything is in three places:

- `run-reviewers.sh`, first lines: the models and their effort. **If you do not have these models, change them before the first run.**
- `prompts/`: the questions each reviewer gets.
- `SKILL.md`: the order and the rules.

**Without Codex:** in `run-reviewers.sh`, change the four lines that call `run_codex`
(`sol`, `sol-delta`, `codex`, `codex-delta`) to `run_claude`,
and put Claude models in `SOL_MODEL` and `CODEX_MODEL`.

## Run it on its own

To make your session start the review after every plan and every finished change,
add this to `~/.claude/CLAUDE.md`:

```markdown
## Review workflow (main session only; never inside a reviewer session)
- Before non-trivial work: write the plan to a file and run `review-baton plan <file>` at once.
  Never call EnterPlanMode yourself; plan mode is only the user's (Shift+Tab).
- If the user put you in plan mode, the next step after the plan file is `review-baton plan`, not implementation:
  call ExitPlanMode only to start it (say so in the request), even if the user approves "implement".
  No code edits before it stops.
- Non-trivial plan → `review-baton plan` until it stops; then implement.
- Implementation done → `review-baton pr` until it stops.
```

## What is in the folder

| File | What it does |
|---|---|
| `SKILL.md` | The rules for your main session |
| `run-reviewers.sh` | Starts one reviewer, read only. Models are in the first lines. |
| `make-context.sh` | Builds the context for a round, and the delta |
| `metrics.md` | Your statistics of runs. Starts empty. |
| `prompts/claude-*.txt` | Questions for Claude: plan, PR, later rounds |
| `prompts/codex-*.txt` | Questions for Sol and Astra |
| `prompts/sonnet-*.txt` | Sonnet's role for the plan and the PR |
| `prompts/footer.txt` | Rules for every reviewer |

Round files go to your session's temporary folder: `review-baton/<task>/decisions.md` and `round-N/<reviewer>.md`.
If a round fails, read the `.log` file next to it.

## License

[MIT](LICENSE)
