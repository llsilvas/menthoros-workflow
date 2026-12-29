# Changelog

Todas as mudanças relevantes do `menthoros-workflow`. Formato: [Keep a Changelog](https://keepachangelog.com/),
versionamento [SemVer](https://semver.org/).

## [1.13.0] — 2026-12-28
### Added
- Sonnet as the fallback for Codex at the DoR (`/implement init`): when Codex is unreachable, a fresh-context
  pass on the `spec-reviewer` agent (`scripts/claude-run.sh dor` from the skills repo, or a subagent with
  `model: sonnet`), recorded as `--reviewer sonnet`. Founder decision of 2026-12-28. It is the same family
  as the author, so `review-log.py check` accepts it but prints `obs:` saying the cross-model pass did not
  run, and the command says to report it as such.
- `review-log.py`: a `sonnet` record satisfies the cross-model requirement and a `NOT READY` from it gates;
  the `obs:` line keeps the difference visible in the PR body.
### Changed
- Kimi retired as fallback in `/change`, `/implement init` and `/qa`: the subscription was cancelled on
  2026-12-28. `scripts/kimi-review.sh` stays in the repo and `--reviewer kimi` records still count (legacy),
  but no command calls it. `/qa` falls back from Codex straight to DeepSeek.

## [1.14.0] — 2026-12-28
### Added
- **ROI ledger in `/done` (A9).** New step `2b`: after `## Validação pós-deploy` (or at the end), the
  command writes a `## ROI ledger` block in `tasks.md` — `prometido`, `metrica`, `ler_em` (today + 30
  days) and `entregue`. The result is read 30 days later, not at merge time: closed is not proven.
- `scripts/roi-ledger.py`: reads the block in a `tasks.md` (exit 0 ok / 1 due / 3 no block) or scans
  `openspec/changes` and prints `DUE`, `OK` lines plus the count of ledgers due without a reading. A due
  ledger is filled with the measured value and its source, or `sem dado — <motivo>`. It never blocks
  archiving.

## [1.12.1] — 2026-12-27
### Fixed
- `kimi-review.sh spec`: the prompt now carries the `spec-reviewer` "Severity and verdict" rule and asks to
  quote the spec before claiming something is missing. Without it Kimi inflated gaps to Major.

## [1.12.0] — 2026-12-27
### Added
- `scripts/kimi-review.sh`: cross-model review with Kimi Code (read-only, over a copy without `.env*`), the
  first fallback when Codex is unreachable or out of quota, including the DoR at `/menthoros-workflow:implement init`.
### Changed
- `review-log.py check`: a `kimi` record satisfies the cross-model pass; a `NOT READY` from it gates.
- `/qa`: DeepSeek runs only when both Codex and Kimi fail.

## [1.11.0] — 2026-12-26
### Added
- `scripts/review-log.py`: saves every DoR and QA review in full at `menthoros-product/reviews/<change-id>/`
  and answers whether the DoR holds for the spec as it is now. The verdict is tied to a hash of
  `proposal.md`, `design.md` and `specs/**`, not to a commit: rewriting history keeps it, editing the spec
  does not. `waive` records a founder waiver with the quote; `carry` declares an edit that voids nothing.
### Changed
- `/implement`: records each review, and checks the DoR in `init`, in a single task and in `run`. Waivers and
  verdicts are no longer written in `proposal.md`, which changed the very content they referred to.
- `/pr`: requires a valid, committed DoR record and shows waivers and declared edits in the PR body.
- `/qa`: records its reviews (not a gate). Its text said the reviewers run on Haiku; they run on Sonnet.
- `spec-reviewer`: ends with a `VEREDITO:` line and does not read earlier reviews.

Nothing is blocked by a hook yet: enforcement on PR creation comes after the record proves itself in a real
change (R10-ENG-017/019). Design: `menthoros-brain/10-Product/Engineering Workflow/R10-Agentic Delivery Readiness/31-Proposta Tecnica - ENG-017 e ENG-019.md`.

## [1.10.5] — 2026-12-22
### Changed
- `/implement init` (Mode A, step 2): only an edit that changes what gets built or how it is proven voids
  the DoR verdict; giving a Minor its destination and refining the plan do not. In doubt, it voids.
- `/implement init` (Mode A, step 2): a gap raised by both reviewers is Major only when it hits a decision, a
  premise or a criterion, or produces wrong behavior. Replaces the 1.10.1 rule that escalated it always.
- `/change`: the review prompt for another machine is given only after the spec commit is on the remote.
### Added
- `/change`, step 3c: every premise the code can answer is checked before the spec is finished, never
  deferred to a task; "who is affected" needs route and role.

Together the 1.10.1 rules did not terminate: an S-size fix took six rounds, the last five READY.
Evidence: `menthoros-brain/10-Product/Engineering Workflow/R11-Spec Harness/teste-fora-da-amostra/00-Registro do Teste.md`.

## [1.10.4] — 2026-12-18
### Changed
- `spec-reviewer`, lenses: four questions added or widened from findings confirmed in the code of
  `add-injury-clearance-flow` on 2026-12-18 — user free text reaching an AI prompt (L3.7), an error swallowed
  on the real client path (L5.7), a partial payload nulling a field (L2.4), unsaved or debounced input lost
  when a new control navigates (L7.2).

Evidence: `menthoros-brain/10-Product/Engineering Workflow/R11-Spec Harness/calibracao/resultados/confirmacao-achados-injury-20261218.md`.

## [1.10.3] — 2026-12-18
### Changed
- `/implement init` (Mode A, step 2): on Full track the first DoR round is **two independent
  `spec-reviewer` passes** in parallel, fresh context each, and the gaps are united. In the R11 calibration
  four runs of the same reviewer over the same spec agreed on one finding only; each run is a sample.
- `spec-reviewer`, lens L2.1: asks for every call site that saves or updates the entity, with `file:line`,
  and whether the spec's rule covers each. The looser wording let the reviewer list only the writers that
  touch the change's fields and miss two writers left without the lock.
- `spec-reviewer`, lenses: one numbered answer per question, no merged summaries.

Evidence: `menthoros-brain/10-Product/Engineering Workflow/R11-Spec Harness/calibracao/resultados/pontuacao-r7.md`.

## [1.10.2] — 2026-12-17
### Added
- `spec-reviewer`: "Risk lenses" section — nine lenses (transaction, concurrency, readers of changed state,
  deletion/health data, API contract, time, front-end lifecycle, criteria and tests, size) with the questions
  the reviewer answers with `file:line` or "not checked" before the verdict, reported in a "Lentes" section.
  An answer that contradicts a statement in the spec is at least Major. In the R11 calibration the lenses
  led the reviewer to two facts no review had reached (a `REQUIRES_NEW` write outside the transaction the
  spec claimed; two writers of a row left without the lock), kept the control READY, and cost 30–60% more
  time per review. Tested in-sample only.

Evidence: `menthoros-brain/10-Product/Engineering Workflow/R11-Spec Harness/calibracao/resultados/pontuacao-r6.md`.

## [1.10.1] — 2026-12-17
### Changed
- `spec-reviewer`: new "Severity and verdict" section. Gaps are classified Critical / Major / Minor and the
  verdict is **NOT READY only with at least one Critical or Major**; Minor-only is READY. The reviewer
  starts from the spec's decisions, checks the premise each one depends on in the code, and closes with the
  decisions checked (`sustains` / `does not sustain`). Before, the gate returned NOT READY on every spec in
  the R11 calibration, including the control.
- `/implement init` (Mode A, step 2): **a corrected spec has no verdict** — any edit after a review voids
  it, and the `spec-reviewer` (plus Codex, when reachable) runs again before the branch is opened.
  Contesting a finding no longer closes it.
- `/implement init` (Mode A, step 2): on READY, every Minor gap becomes a task in `tasks.md` or is dismissed
  by the user; a gap raised by both reviewers, or described as producing wrong behavior, is treated as Major.
### Removed
- `/implement init`: the DeepSeek `spec` fallback for an unreachable Codex. With Codex down the
  cross-model pass is reported as not run and the user chooses to wait or to waive it. The script's `spec`
  mode and its tests stay; `/qa` keeps its DeepSeek fallback over the diff.

Evidence: `menthoros-brain/10-Product/Engineering Workflow/R11-Spec Harness/calibracao/resultados/pontuacao-r4.md`.

## [1.10.0] — 2026-11-04
### Changed
- `/implement init` creates a **git worktree per change** (`<workspace>/.worktrees/<repo>-<change-id>`, from
  `origin/develop`, or on the existing branch) and `cd`s into it, instead of `git checkout -b` in the repo's
  main directory. HEAD belongs to the directory, not the session: the checkout switched the branch of every
  session sharing that directory (incidents 2026-08-09 and 2026-11-04). Copies the ignored `.env*` and runs
  `npm ci` on the front. Deliberately **not** `EnterWorktree`: inside it the harness refuses git on other
  repos (Kanban in `menthoros-brain`, archive in `menthoros-product`) and, with the `rtk` hook, any git.
- `/implement` Modes B/C require the session to be in the change's worktree (`cd` into it, or STOP).
- `/done` cleans up without checkout: `pull --ff-only`, `worktree remove`, `branch -d` (`-D` only with
  user confirmation after a squash merge).
### Added
- `git-guard`: blocks branch switches (`checkout -b/-B`, `switch`, `checkout <ref>`) in the **main
  worktree** of repos that have `develop`, including global options (`-c k=v`, `--no-pager`), combined
  short flags (`-qb`) and remote-only branch names (DWIM); allows file checkout, `restore` and any
  secondary worktree. The repo is resolved per segment from `git -C <dir>`, else `cd <dir> &&`.
### Fixed
- `git-guard`: commit/merge checks now match `git -C <dir> commit` and `git -c k=v commit` (they only
  matched `git commit`), and the hook resolves paths from the session `cwd` sent in the hook input instead
  of the hook process's own cwd.

## [1.9.1] — 2026-09-18
### Added
- `tests/validate-manifests.py`: regression guard for the 1.8.2 failure class — checks `hooks.json` has
  the top-level `"hooks"` wrapper (and its script paths exist) and that `plugin.json`/`marketplace.json`
  versions match. Without a manifest guard, a broken plugin load makes `/implement`/`/qa`/`/pr`/`/done`
  fall through *silently* to any globally-installed skill sharing the name (e.g. `mattpocock/skills`'
  generic `implement`/`qa`, present in this environment at `~/.agents/skills/`) instead of erroring —
  wrong logic runs with no signal that the plugin didn't load. Wired into `tests/run.sh` and CI, replacing
  the CI step that only checked JSON *syntax* (the 1.8.2 file was syntactically valid, just structurally
  wrong).

## [1.9.0] — 2026-09-18
### Added
- `scripts/deepseek-review.sh`: cross-model review via a DeepSeek API (`review`/`adversarial` modes),
  used as **fallback** for `/codex:review` and `/codex:adversarial-review` in `/qa` and `/implement init`
  when the Codex CLI/plugin is unreachable — the gate always keeps a second model, never silently
  degrades to Claude-only. Needs `DEEPSEEK_API_KEY` (see `.env.example`).
### Fixed
- **Docs vs reality:** README's "Haiku — loop/checklist" tier claimed `frontend-reviewer` and
  `spec-reviewer` run on Haiku; both drifted to Sonnet across version-bump commits (`053588c`, `3a2b909`)
  with no decision record. README now states the actual live model per agent instead of the stale target.

## [1.8.2] — 2026-09-03
### Fixed
- **Carga do plugin:** `hooks/hooks.json` agora envolve os eventos num objeto `"hooks"`, formato exigido pelo
  Claude Code atual. Sem isso o plugin falhava ao carregar e `/implement`, `/qa`, `/pr` e `/done` caíam nas
  skills homônimas de `~/.claude/skills`.

## [1.8.1] — 2026-06-18
### Changed
- **Custo:** reviewers leves agora em **Haiku** (`clean-code-reviewer`, `frontend-reviewer`, `spec-reviewer`);
  `security-reviewer`, `code-reviewer` e `product-reviewer` seguem em **Sonnet** (julgamento de maior risco/nuance).

## [1.8.0] — 2026-06-18
### Changed
- **Renomeados para nomes mais intuitivos:** `/ship` → **`/pr`** (deixa claro que abre um Pull Request, não faz deploy) e `/land` → **`/done`** (finaliza pós-merge). `/change`, `/implement` e `/qa` mantidos.

## [1.7.0] — 2026-06-13
### Changed
- **Fluxo PR-first:** `/ship` agora **abre um Pull Request** (`gh pr create`) em vez de mergear localmente —
  `develop` é integrada só no remote (CI verde + branch protection).
- `git-guard` passou a **bloquear merge local** na `develop`/`main` (integração só via PR).
- `/implement init` ganhou um **passo de plano**: refina o `tasks.md` contra o código real, com `verify:` por task.
### Added
- Comando `/land`: pós-merge — arquiva a change, atualiza o `SPRINTS.md` e limpa a branch.

## [1.6.0] — 2026-06-13
### Added
- Subagent `spec-reviewer`: **Definition-of-Ready** gate no `/implement init` (Full track) — barra spec
  sem critério de aceite testável, métrica, dependências resolvidas, impacto de dados/contrato ou rollback.
- **Varredura de premissas** no `/change` (Full): passo `common-ground` que expõe e valida suposições;
  seção **Open Questions & Assumptions** obrigatória no proposal.
- Regras de spec no `openspec/config.yaml`: critérios de aceite (Given/When/Then), Open Questions, métrica de sucesso.

## [1.5.0] — 2026-06-13
### Added
- Subagent `product-reviewer`: lente de produto **centrada no treinador** (otimizar a rotina do coach +
  coach-in-the-loop), rodado no `/change` em Full track ao lado do `the-fool`. Avalia valor antes de
  implementar; verdict Go/Refine/Reconsider.

## [1.4.0] — 2026-06-13
### Added
- Hook `migration-guard` (PreToolUse/Edit·Write·MultiEdit): bloqueia migration Flyway com DDL
  destrutivo (`DROP TABLE` / `TRUNCATE` / `DROP COLUMN`); override explícito via
  `MENTHOROS_ALLOW_DESTRUCTIVE_MIGRATION=1`. Cobre a última confirmation gate do CLAUDE.md.
- 7 testes do `migration-guard` na suíte (`tests/run.sh`) — 26 testes no total.
### Project
- `LICENSE` (MIT), este `CHANGELOG.md` e CI (GitHub Actions) validando os manifests e rodando
  `tests/run.sh` a cada push/PR.

## [1.3.1] — 2026-06-13
### Added
- Suíte de testes dos hooks sem dependências (`tests/run.sh`): matriz do `git-guard` e lógica de
  decisão do `qa-gate` (com stubs de `mvnw`/`npm`).

## [1.3.0] — 2026-06-13
### Added
- Comando `/change`: início do funil — classifica Tamanho·Trilha e cria a change OpenSpec
  (proposal + tasks; `design.md` + pre-mortem `the-fool` no Full track).

## [1.2.0] — 2026-06-13
### Added
- `/implement run <id> --step`: autopilot supervisionado (pausa por seção). Dica de trilha:
  Full → `--step`, Fast → `run` puro.

## [1.1.0] — 2026-06-13
### Added
- `/implement run <id>`: modo autônomo que empilha e executa as tasks da change em sequência,
  com freios (para em teste vermelho, pausa em decisão humana, para antes do `/ship`).

## [1.0.0] — 2026-06-13
### Added
- Comandos `/implement` (init + task única em TDD), `/qa`, `/ship` — context-aware (Spring/Vite).
- Subagents `code-reviewer`, `security-reviewer`, `frontend-reviewer`, `clean-code-reviewer`.
- Hooks `git-guard` (PreToolUse/Bash) e `qa-gate` (Stop).
- Tooling em inglês com deferência ao `CLAUDE.md` de cada repo para o idioma da saída (PT-BR).
