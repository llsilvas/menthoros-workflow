# menthoros-workflow

Claude Code plugin with the Menthoros OpenSpec-first development workflow. **Context-aware**: the commands
and the quality gate detect whether the cwd is backend (Spring, `pom.xml`) or frontend (Vite, `package.json`).

> Tooling language vs output language: the plugin is in **English** (portable tooling), but the work it
> produces (commits, code comments, responses) follows each repo's `CLAUDE.md`, which mandates **PT-BR**.

## Contents
- **Commands:** `/menthoros-workflow:change` (classify + **decompose** keep-vs-split when Size ≥ M), `/menthoros-workflow:implement` (`init` → DoR + plan, `<id> <task>` TDD, `run [--step]` autopilot), `/menthoros-workflow:qa` (Claude reviewers + **cross-model Codex pass, DeepSeek fallback**), `/menthoros-workflow:pr` (opens a PR — no local merge), `/menthoros-workflow:done` (post-merge: archive + SPRINTS + cleanup).
- **Subagents:** `spec-reviewer` (Definition-of-Ready gate, used in `/menthoros-workflow:implement init`), `product-reviewer` (coach-centered product lens, in `/menthoros-workflow:change`), `code-reviewer`, `security-reviewer`, `clean-code-reviewer` (SOLID/patterns), `frontend-reviewer`.

> **Model strategy — tiered review (reliability × cost).** Code review has asymmetric cost (a bug that slips
> through costs far more than the review), so the model tier follows task type × consequence, not a global dial.
> **Current state (2026-09-18):** all 6 subagents run on **Sonnet** — the Haiku tier planned below drifted
> back to Sonnet across a few version-bump commits without a decision record; treat the split below as the
> *target*, not the live config, until it's re-applied.
> - **Haiku — loop / checklist (cheap), target:** `frontend-reviewer`, `spec-reviewer`, `clean-code-reviewer`.
> - **Sonnet — judgment / consequence:** `security-reviewer` (authz / tenant isolation / OWASP),
>   `code-reviewer` (N+1, multi-tenancy, JPA) and `product-reviewer` (value / coach lens, in `/menthoros-workflow:change`).
>   Never Opus — Sonnet is the ceiling here.
> - **Codex — cross-model at the gate:** an independent pass in `/menthoros-workflow:qa` and `/menthoros-workflow:implement init`
>   (`/codex:review`, plus `/codex:adversarial-review` on Full/high-risk) — runs on the OpenAI account,
>   **outside the Claude budget**. Claude+Codex agreement is the strong signal.
> - **Sonnet — fallback for Codex at the DoR** (`/menthoros-workflow:implement init`): when Codex is
>   unreachable, a fresh-context pass on the `spec-reviewer` agent (`scripts/claude-run.sh dor` from the
>   skills repo, or a subagent with `model: sonnet`), recorded as `--reviewer sonnet`. It is the same
>   family as the author: the gate accepts it, the report and the PR body have to say it is not a
>   cross-model pass. Founder decision of 2026-12-28.
> - **Kimi — retired (2026-12-28):** `scripts/kimi-review.sh` stays in the repo untouched but no command
>   calls it. The subscription was cancelled, and the R11/R12 calibration had it approving specs with
>   known defects and returning zero hits in document-only mode.
> - **DeepSeek — last fallback, in `/menthoros-workflow:qa` only:** `scripts/deepseek-review.sh review|adversarial` — runs when
>   Codex/`codex exec` is unreachable, over the branch diff. It is **not** a fallback for the DoR at `init`:
>   a document-only review cannot check a premise against the code (the script's `spec` mode still exists
>   and is tested, but no command calls it). With Codex and the Sonnet fallback down, `init` stops and asks the user
>   to wait or to waive the gate. Needs `DEEPSEEK_API_KEY` in the environment or in a `.env`
>   at or above the cwd — `<workspace>/.env`, outside every repo, is the place. Same verification discipline as Codex: verdict + word cap, check findings against
>   the code before accepting. Planned next: also run it in parallel with the loop/checklist reviewers for
>   a few cycles to validate quality before actually moving `frontend-reviewer`/`spec-reviewer`/
>   `clean-code-reviewer` off Claude.
>
> Hooks cost nothing (local shell).
- **Hooks:** `git-guard` (PreToolUse/Bash — blocks commit on develop, force-push, reset --hard, --no-verify, and local merge into a protected branch), `migration-guard` (PreToolUse/Edit·Write — blocks destructive Flyway DDL: DROP TABLE / TRUNCATE / DROP COLUMN; override with `MENTHOROS_ALLOW_DESTRUCTIVE_MIGRATION=1`), `qa-gate` (Stop — runs the stack's tests when `src/` changes).
- **Scripts** (checks the commands call; all read-only except `review-log.py`, which writes only under
  `menthoros-product/reviews/`; each has cases in `tests/run.sh`):
  `check-traceability.py` (proposal `**Iniciativa:**`/`**Gaps:**`/`**Origem:**` against the G5, plus reverse lookup — `/menthoros-workflow:change`),
  `task-queue.py` (implementation queue of a `tasks.md`, with `## Validação pós-deploy` kept out — `/menthoros-workflow:implement`, `/menthoros-workflow:pr`, `/menthoros-workflow:done`),
  `check-drift.py` (local vs remote vs OpenSpec vs Kanban before publishing — `/menthoros-workflow:done`).
  `review-log.py` (every DoR and QA review saved in full at `menthoros-product/reviews/<change-id>/`, the DoR
  verdict tied to the content of the spec, founder waivers and declared edits — `/menthoros-workflow:implement`,
  `/menthoros-workflow:qa`, `/menthoros-workflow:pr`; it prevents mistakes, it does not authenticate who waived).
  Exit `2` in any of them means "could not verify", never "ok".

## Install (Claude Code CLI)
```bash
# local marketplace (immediate use)
/plugin marketplace add /path/to/menthoros-workflow
# or via a GitHub repo:  /plugin marketplace add <owner>/menthoros-workflow
/plugin install menthoros-workflow
```

## Tests

The hooks are the plugin's value — so they have a dependency-free regression suite (bash + git + python3):

```bash
bash tests/run.sh   # exit 0 = all green
```

Covers the `git-guard` block/allow matrix (commit on develop, force-push, reset --hard, --no-verify; vs. merge --no-ff, feature commits, non-git), the `qa-gate` decision logic (skip when `src/` unchanged; backend vs frontend detection; failure -> exit 2) using stubbed `mvnw`/`npm`, `deepseek-review.sh` argument/preflight validation, and `tests/validate-manifests.py` — a **regression guard for the exact 1.8.2 failure**: when `hooks.json` isn't wrapped in a top-level `"hooks"` key (or `plugin.json`/`marketplace.json` versions drift apart), the plugin fails to load and the short command names (`implement`, `qa`, `pr`, `done`) silently fall through to any globally-installed skill of the same name (e.g. `mattpocock/skills`' generic `implement`/`qa`) instead of erroring. Wired into CI.

## What `git-guard` is and is not
`hooks/git-guard.py` is local accident prevention, not a security boundary: what reaches
`develop`/`main` is decided by branch protection on the server. It splits the command into
segments (quote-aware), and judges each `git` by subcommand, arguments and the repository it
actually runs in (`cd`, `pushd`, `git -C`, inline `GIT_DIR`/`GIT_WORK_TREE`, variables assigned in
the same command, `bash -c`).

It blocks: commit on `develop`/`main` (and `master` outside the master-only repos); hook bypass
(`--no-verify`, `commit -n`, `-c core.hooksPath`); `reset --hard`; push that forces, deletes or
targets a protected branch (`+ref`, `src:develop`, `--force-with-lease`); local `merge` into a
protected branch; `pull` on `develop`/`main` without `--ff-only`, or bringing another branch into
a protected one; branch switch in the main worktree of a repo that has `develop`. `push -n` is a
dry run and `merge -n` is no-stat: neither is blocked.

Not covered, by design (it is not a shell interpreter): git/shell aliases and scripts that call
git; `export GIT_DIR`; directories, subcommands or refs that come from `$(...)` or globs; push
destinations set only by configuration. Unbalanced quotes fall back to a degraded split that
ignores quoting.

## Migration note
When installing the plugin, remove the duplicated `.claude/` files in each repo so the hooks do not run
twice: `commands/{implement,qa,ship}.md`, `agents/*`, `hooks/{git-guard,qa-gate}.sh` and the `"hooks"`
block in `.claude/settings.json` (keep `enabledPlugins`, `mcpServers`, `permissions`).

## Command names
Always invoke the namespaced form: `/menthoros-workflow:change`, `:implement`, `:qa`, `:pr`, `:done`.
A plugin command only owns its short name when nothing else uses it, and a user-level skill called
`implement` or `qa` wins: typing the short form then runs that skill, with no warning.

To make the collision fail loudly in a workspace, add to its `.claude/settings.local.json`:

```json
{ "skillOverrides": { "implement": "off", "qa": "off" } }
```

The short form then answers `Skill "implement" is disabled via skillOverrides`. It does **not**
redirect to this plugin, and the user-level skills stay installed for every other project.
`tests/validate-manifests.py` fails on any short-form reference in `commands/`, `agents/` or this
file.
