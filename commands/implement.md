---
name: implement
description: "Start a change (init), implement ONE task with TDD, or run ALL tasks autonomously — detects backend (Spring) or frontend (Vite)"
category: workflow
argument-hint: "init <change-id>  |  run <change-id> [--step]  |  <change-id> <task-id>"
---

Detect the stack from the cwd: **backend** if `pom.xml`/`mvnw` exist; **frontend** if `package.json` (Vite) exists.
The repo's `CLAUDE.md` is the canonical source of rules — follow it, including the output language (it mandates PT-BR for responses, comments and commits). Three modes, chosen by the first token of the arguments.

## Mode A — `init <change-id>` (prepare the branch)

Do not implement anything. Follow the "Diretrizes de Git" in the root `CLAUDE.md` (pattern `<tipo>/<change-id>`,
where `<tipo>` is the Conventional Commits type — `feat`/`fix`/`refactor`/`test`/`docs`/`chore` — that
dominates this change's scope; read `proposal.md`'s "What Changes" to decide, and ask the user if it's
genuinely ambiguous):

1. Resolve `<change-id>` (the OpenSpec spec name): validate via `openspec show <change-id>` or
   `menthoros-product/openspec/changes/<change-id>/`. If omitted, list the active changes and ask the user to pick.
2. **Definition of Ready:** run the `spec-reviewer` over the change. **On Full track (Size ≥ M), the first
   round is two `spec-reviewer` passes**, each in its own subagent with a fresh context, launched in
   parallel and given the same request — neither sees the other's output. Take the **union** of their gaps:
   a gap raised by either pass counts, and the round is NOT READY if either pass says so. One review is a
   sample of a spec's defects, not the list of them: the same reviewer over the same spec returns a
   different subset each run (R11 calibration, 2026-12-18), which is what turned DoR into many serial
   rounds. Re-reviews after a correction need one pass. In parallel, run an independent
   cross-model pass with **Codex** over the spec (outside the Claude quota) — it challenges the proposal's
   assumptions, tradeoffs and design choices instead of just checking DoR boxes. Consolidate both: a gap
   flagged by **both** Claude and Codex is a strong signal (raise its priority); where they diverge,
   investigate before dismissing. If either verdict is **NOT READY** (at least one Critical or Major gap —
   see the `spec-reviewer`'s "Severity and verdict"), STOP and report the gaps — do not open a branch for
   an unready spec.

   **Record every review, whatever its verdict.** Each reviewer ends with a last line `VEREDITO: READY` or
   `VEREDITO: NOT READY`. Save its final message in full, unedited, to a temporary file and record it
   before touching the spec:
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/review-log.py" record --product <workspace>/menthoros-product --change <change-id> --gate dor --round <n> --reviewer spec-reviewer|codex|sonnet --file <file>`.
   Reviewers of the same spec content share the round number; a corrected spec starts the next one. The
   verdict is read from the text, never typed by the session, and it is tied to the spec content **on disk
   when you record**, so do not edit the spec while a review is running. Exit `1` = refused, with the
   reason: fix the cause (usually a missing last line — ask the reviewer again), never the review's text.
   Reviews live in `menthoros-product/reviews/<change-id>/`; never pass that folder to a reviewer.

   **A spec whose content changed has no verdict.** A verdict belongs to the content it was given on
   (`proposal.md`, `design.md`, `specs/**`), not to a commit. Before step 3, run
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/review-log.py" check --product <workspace>/menthoros-product --change <change-id>`: exit `0` = the DoR holds for the spec as it is now; exit `1` =
   it does not, and the output says why; exit `2` = could not verify, never a pass. `tasks.md` is outside
   the hash, so review its edits yourself. When the content changed after a READY, classify every edit:
   - **Voids the verdict:** anything that changes what gets built or how it is proven — a decision, a
     premise, an acceptance criterion, scope or non-goals, the contract, data or migration, rollback; in
     `tasks.md`, a task that adds, removes or weakens behavior relative to the spec. This includes edits made
     to close a review's Critical or Major gaps.
   - **Does not void it:** giving a Minor gap its destination in `tasks.md`; filling in a missing item that
     does not change what gets built (e.g. a success metric or a one-line rollback on an XS fix); the plan refinement of step 6
     (order, dependencies, `verify:` lines); a dated record of a decision, waiver or verdict that changes
     nothing above; typos and formatting.
   - In doubt, it voids.

   When it is void, run the `spec-reviewer` again over the corrected spec, and Codex again. When no edit
   voids it, declare that with
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/review-log.py" carry --product <workspace>/menthoros-product --change <change-id> --reason "<why no edit changes what gets built or how it is proven>"`;
   the declaration is shown in the PR. Never use `carry` for an edit that closes a Critical or Major gap. Contesting a finding does not close it: only a new pass by a reviewer that reads
   the code does. The author does not approve their own correction.

   **READY does not discard the Minor gaps.** Before step 3, give every Minor gap a destination and
   report which went where: either it becomes a task in `tasks.md` (with its `verify:` line, in step 6),
   or the user dismisses it explicitly. Never drop one silently. **Do not rewrite the
   spec to close a Minor:** an edit that changes its content opens a new round for a gap that did not block.

   **Two reviewers raising the same gap raises its priority, not its severity.** Treat a gap as Major and
   STOP, whatever its label, when it hits a decision, a premise or an acceptance criterion, or when the
   reviewer describes it as producing wrong behavior. Otherwise it stays Minor even if both raised it.

   Why (out-of-sample test of 2026-12-18, R11): with "any edit voids the verdict" plus "every Minor gets a
   destination" plus "raised by both is Major", an S-size fix went through six DoR rounds, the last five
   already READY.

   **The Codex pass is mandatory on every track, Fast included.** It used to be optional on Fast, and the
   record killed that: on `add-coach-settings-page` (XS · Fast) it caught a **blocker** — an acceptance
   criterion describing a flow that the previously-merged change had made unreachable, because the layout
   gate returns before the `Outlet`. Two Claude reviewers and the author had missed it. Across this
   workstream Codex has rejected the DoR every time it ran, always with a real finding. Size is a poor
   proxy for "the spec is right": a small change built on top of a fresh one is exactly where stale
   assumptions hide.

   **Fast track still skips the rest** — no `design.md` required, no reviewer battery. Only the Codex pass
   and the testable-acceptance-criteria check are non-negotiable.

   **Invocation:** `/codex:adversarial-review` when the plugin command is reachable; otherwise
   `codex exec -o <file>` with the spec paths (`-o` saves only the final message, which is what gets
   recorded). Ask for the last line `VEREDITO: READY` or `VEREDITO: NOT READY` and a word cap — unbounded
   prompts make it echo file contents instead of reviewing. Always verify a finding against the code before accepting it: one
   claim per review has been wrong so far, and accepting it would have written a false rationale into the
   repo permanently.

   **Codex unreachable — Sonnet fallback (founder decision, 2026-12-28).** If Codex is not reachable at
   all (CLI missing/unauthenticated, or the account hit its usage limit), run a fresh-context DoR pass
   with **Sonnet** over the spec and the code, in the background, and record its output with
   `--reviewer sonnet`. It satisfies `review-log.py check`, and a `NOT READY` from it gates.
   - `bash <skills repo>/scripts/claude-run.sh dor --change <change-id> --sha <sha>` when that script is
     reachable: read-only snapshot with the change at the pushed SHA and the code at `origin/develop`,
     the plugin's `spec-reviewer` agent, no access to the author's reasoning;
   - otherwise a fresh subagent on the `menthoros-workflow:spec-reviewer` agent with `model: sonnet`,
     over the same change, told to also challenge the proposal's premises and tradeoffs, not only the
     DoR boxes.
   **Say which reviewer ran.** The Sonnet pass is a second lens on a different prompt and context, not a
   cross-model pass: it shares the author's family. Write that in the report and in the PR body, and do
   not present it as Codex. The Kimi fallback (`kimi-review.sh`) is retired: the subscription was
   cancelled on 2026-12-28, and the calibration had it approving defective specs.

   **Sonnet fallback unreachable too — there is no document-only fallback.** Neither the cross-model pass
   nor the Sonnet fallback ran: say so, do not count it as done, and do not substitute
   `deepseek-review.sh spec`. STOP and ask the user to choose: wait, or waive the gate for this change.
   A waiver is the user's decision, never the session's; record it, quoting the user's own words, with
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/review-log.py" waive --product <workspace>/menthoros-product --change <change-id> --reviewer codex --quote "<what the user wrote>" --reason "<why>"`.
   Do not write waivers or verdicts in `proposal.md`: that edit changes the content the verdict is tied to.
   The `spec-reviewer` pass is still required and still gates.

   Why (calibration of 2026-12-17, `menthoros-brain`, R11): a reviewer that only receives the spec
   documents cannot check a premise against the code. Across 15 document-only reviews of specs with known
   defects, none found the main defect; one model rejected every spec, the other approved almost all of
   them. On `add-pwa-update-notice` the corrected spec was reviewed only by that fallback and the change
   shipped with a defect the `spec-reviewer` finds in about a minute when it reads the installed library.
3. `review-log.py check` (step 2) exited `0`; otherwise STOP. Commit the change's `reviews/<change-id>/` in
   `menthoros-product` by explicit path. Clean tree: if there are other uncommitted changes, STOP and warn.
4. **Worktree da change — nunca checkout no diretório principal.** HEAD é do diretório, não da sessão:
   um checkout no principal troca a branch de toda sessão que estiver nele (incidentes 2026-08-09 e
   2026-11-04 no `CLAUDE.md` raiz). O principal fica sempre em `develop`; o `git-guard` bloqueia troca
   de branch ali. Path: `<workspace>/.worktrees/<repo>-<change-id>`, com `<repo>` = `backend` | `front`
   (uma change que toca os dois tem um worktree em cada). Os comandos `git worktree`/`branch`/`fetch`
   abaixo rodam no repo principal (`git -C <workspace>/apps/menthoros-<repo> ...`).
   - `git worktree list` já mostra esse path → reusa, não cria.
   - Branch `*/<change-id>` já existe (`git branch --list '*/<change-id>'`, qualquer `<tipo>`) →
     `git worktree add <path> <branch>`.
   - Senão → `git fetch origin develop` e
     `git worktree add <path> -b <tipo>/<change-id> origin/develop`.
   - Worktree novo: copiar os `.env*` ignorados do principal (backend: `.env`, `.env.local`; front:
     `.env`) — são segredos, cópia local, nunca `git add`; no front, `npm ci`.
   - Entrar com `cd <path>`. **Não usar `EnterWorktree`:** com ele o harness recusa git em outro repo
     (o passo 5 commita no `menthoros-brain`, o `/menthoros-workflow:done` no `menthoros-product`) e, com o hook do `rtk`
     ativo, recusa qualquer git. O `cd` persiste entre comandos porque `.worktrees/` fica dentro do
     diretório de trabalho da sessão (a raiz do workspace).
   - Daqui em diante, todo comando de código e git desta change roda no worktree — conferir com
     `git branch --show-current` antes de cada commit.
5. **Kanban do `menthoros-brain`:** move o card `<change-id>` de **🔴 A Fazer** para **🏃 Fazendo** em
   `menthoros-brain/10-Product/Kanban - Menthoros.md` — repo irmão dentro do workspace (remote
   `llsilvas/menthoros-brain.git`, branch `master`; não confundir com `/Volumes/MenthorosVault`, o share
   SMB do homelab com o mesmo conteúdo mas sem histórico git). Commit por path explícito (ver regra de
   sessão paralela do `CLAUDE.md` raiz — este repo de notas tem o mesmo risco do `menthoros-product`:
   todas as sessões na mesma branch, sem worktree). Kanban plugin do Obsidian — cada card é um
   `- [ ] \`change-id\` ...` + linha de descrição indentada; mover é cortar o bloco inteiro de uma seção
   `##` para a outra, preservando o texto. Se o repo não estiver clonado, avisar e seguir sem bloquear o
   resto do fluxo.
6. **Plan (refine `tasks.md` against the real code):** read `design.md` + `tasks.md` + the actual repo;
   refine the change's `tasks.md` into a concrete execution plan — real sequence/dependencies + a
   `verify:` line per task (how to know it worked). Keep `tasks.md` as the single source (no separate plan file).
   Anything that can only run after the merge or the deploy (smoke in an environment, a metric
   measurement, a production check) goes under the final section `## Validação pós-deploy` — exact
   title — and stays there: never move such an item into the implementation tasks to "finish" it.
7. Report the branch, the base commit, the worktree path, and that the plan is ready for `run`.

## Mode B — `<change-id> <task-id>` (implement ONE task with TDD)

1. Read the repo's `CLAUDE.md` and the OpenSpec change.
2. One task at a time, in scope. First classify it: `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/task-queue.py" <tasks.md> --task <task-id>`.
   Exit `3` (`post-deploy`): STOP — that item is a post-deploy validation, not implementation work; it is
   recorded by `/menthoros-workflow:done`, with evidence from the environment. Exit `1`: the task does
   not exist — STOP and show the queue. Exit `2`: `tasks.md` unreadable — STOP.
3. Follow the repo Standards (controller/DTO/service/multi-tenancy on backend; hooks/tokens/generated-client on frontend).
4. **TDD red -> green -> refactor:**
   - **Backend:** write the test first (JUnit 5 / Mockito / AssertJ; `springboot-tdd` skill); validate `./mvnw clean test`.
   - **Frontend:** write the test first (Vitest + Testing Library); validate `npm run lint && npm run build && npm run test:run`.
   - Tasks with no testable behavior may skip the test — justify it.
5. Mark the task `[x]` in `tasks.md` and report files/validation/follow-ups.

The branch must already exist (Mode A), the work runs in its worktree and the DoR must hold (same
preconditions as Mode C, step 1). Never `--no-verify` / `@SuppressWarnings` / casts to bypass.

## Mode C — `run <change-id> [--step]` (autonomous: stack and execute all remaining tasks in sequence)

Work the change's `tasks.md` top to bottom, autonomously, on the already-created branch — but stop the moment something can't be resolved safely.

1. **Precondition:** a branch matching `*/<change-id>` must exist (Mode A) — check with
   `git branch --list '*/<change-id>'`. If not, STOP and tell the user to run `/menthoros-workflow:implement init <change-id>`.
   The session must be in the change's worktree: if `git branch --show-current` is not that branch,
   find its path in `git worktree list` and `cd` into it (no `EnterWorktree` — see Mode A, step 4). If the
   branch has no worktree, STOP and tell the user to run `/menthoros-workflow:implement init <change-id>`; never `checkout`
   it in the main directory.
   The DoR must hold for the spec as it is now:
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/review-log.py" check --product <workspace>/menthoros-product --change <change-id>` exits `0`. On `1`, STOP, show the output and go back to Mode A, step 2; on
   `2`, STOP. A change whose DoR predates version 1.11.0 has no `reviews/<change-id>/`: say so and ask the
   user whether to review again or go on without a record.
2. Build the queue with `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/task-queue.py" <tasks.md>` — the unchecked (`[ ]`) implementation
   tasks, in order. That output **is** the queue, in every entry path: a fresh `run`, a resumed `run`,
   and `--step`. Items under `## Validação pós-deploy` are never in it: do not implement, simulate or
   mark them here. Exit `2` (unreadable `tasks.md`) is not an empty queue — STOP. Mirror the queue with
   TodoWrite so progress is visible.
3. For each task, in order:
   - **If it needs a human decision** — a product/scope call, an external dependency to confirm, anything phrased "decidir/confirmar", branch creation, or a destructive op — **PAUSE and ask**. Never guess.
   - Otherwise implement it with the **Mode B TDD flow** and the repo Standards.
   - Validate with the stack gate (backend `./mvnw clean test`; frontend `npm run lint && npm run build && npm run test:run`). **If it fails and you cannot fix the root cause within scope, STOP** — leave the task `[ ]`, report, and do not move to the next task.
   - On success: mark the task `[x]` in `tasks.md` and **commit per logical section** (Conventional Commits in PT-BR, on the change's branch) as a checkpoint.
4. When the queue is done, run the **quality gate** (`/menthoros-workflow:qa`): delegate `code-reviewer` + `security-reviewer` (backend) or `frontend-reviewer` (frontend), plus `clean-code-reviewer`, in parallel; consolidate a prioritized report.
5. **STOP before shipping.** Do NOT merge or push to `develop`. Report the final status (tasks done/blocked, QA findings) and tell the user to run `/menthoros-workflow:pr <change-id>` (explicit confirmation required; the git-guard hook blocks direct writes to `develop` anyway).
   An empty queue means the engineering is complete, not the change: list what
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/task-queue.py" <tasks.md> --post-deploy` still shows as pending validation after the deploy.

**Supervision — `--step`:** when called as `run <change-id> --step`, **pause for the user's confirmation at the end of each logical section** (right after its checkpoint commit) before starting the next — supervised autopilot. Without `--step`, run the whole queue and stop only on the semantic gates above (test failure, human-decision task, pre-ship). This is per **section**, never per task — per-task confirmation would just be Mode B with extra steps.

Recommended supervision by track (see the playbook): **Full track (M/L/XL) -> use `--step`**; **Fast track (XS/S) -> plain `run`**. Start with `--step` on a new flow and drop it once the autopilot has proven reliable.

Boundaries: one change's scope only; never mix changes; never `--no-verify`; never auto-merge/auto-ship. Prefer pausing over guessing.
